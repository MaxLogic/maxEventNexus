unit MaxEventNexus.Shutdown.Tests;

interface

uses
  System.Classes, System.Diagnostics, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.DeferredReset.Tests, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestShutdown = class(TmaxTestCase)
  private
    procedure CheckActive(aMode: TmaxDelivery; aConcurrent: Boolean);
  published
    procedure ActiveTimeoutAndRetry;
    procedure HeldMainAndMailbox;
    procedure SelfUnsubscribe;
    procedure CancelNamedReplay;
    procedure CancelAttributed;
    procedure AttributedDrain;
    procedure AttributedRebind;
    procedure AttributedSelfWait;
    procedure AttributedRelease;
    procedure AttributedLateRelease;
    procedure DistinctReceivers;
    procedure AttributedBudget;
    procedure ReentrantFailure;
    procedure ConcurrentWaiters;
    procedure AsyncCompletion;
  end;

implementation

type
  TDeferredReceiver = class
  public
    Hits: Integer;
    [maxSubscribe(TmaxDelivery.Async)]
    procedure Receive(const aValue: Integer);
  end;

  TGroupReceiver = class
  public
    Gate: TTestGate;
    HashCalls, EqualityCalls: Integer;
    Handle: ImaxSubscription;
    Joined: Boolean;
    Hits: Integer;
    function Equals(aObj: TObject): Boolean; override;
    function GetHashCode: Integer; override;
    [maxSubscribe('group.active')]
    procedure Hold;
    [maxSubscribe('group.self')]
    procedure Join;
    [maxSubscribe(TmaxDelivery.Async)]
    procedure Receive(const aValue: Integer);
  end;

  // The binder visits derived methods before base methods.
  TFirstReceiver = class(TGroupReceiver)
  public
    First: TTestGate;
    [maxSubscribe('group.first')]
    procedure HoldFirst;
  end;

procedure TFirstReceiver.HoldFirst;
begin
  First.Started.SetEvent;
  First.Release.WaitFor(15000);
end;

function TGroupReceiver.Equals(aObj: TObject): Boolean;
begin
  Inc(EqualityCalls);
  Result := aObj is TGroupReceiver;
end;

function TGroupReceiver.GetHashCode: Integer;
begin
  Inc(HashCalls);
  Result := 1;
end;

procedure TGroupReceiver.Hold;
begin
  Gate.Started.SetEvent;
  Gate.Release.WaitFor(15000);
end;

procedure TGroupReceiver.Join;
begin
  Inc(Hits);
  if Handle <> nil then
    Joined := Handle.WaitAndUnsubscribe(5000);
end;

procedure TGroupReceiver.Receive(const aValue: Integer);
begin
  Inc(Hits);
end;

procedure TTestShutdown.AttributedDrain;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lPrevious: IEventNexusScheduler;
  lTarget: TGroupReceiver;
  lWorker: TThread;
begin
  lBus := maxBus;
  lBus.Clear;
  lPrevious := maxGetAsyncScheduler;
  lHeld := THeldScheduler.Create;
  maxSetAsyncScheduler(lHeld);
  lTarget := TGroupReceiver.Create;
  lTarget.Gate := TTestGate.Create;
  lWorker := NewTestWorker(
    procedure
    begin
      lBus.PostNamed('group.active');
    end);
  try
    lTarget.Handle := AutoSubscribeWaitable(lTarget);
    lWorker.Start;
    Check(lTarget.Gate.Started.WaitFor(5000) = wrSignaled);
    maxBusObj(lBus).Post<Integer>(17);
    CheckEquals(1, lHeld.Queue.Count);
    Check(not lTarget.Handle.WaitAndUnsubscribe(0), 'Running method reported idle');
    Check(not lTarget.Handle.IsActive);
    lHeld.Drain;
    CheckEquals(0, lTarget.Hits);
    lBus.Clear;
    Check(not lTarget.Handle.WaitAndUnsubscribe(10), 'Clear lost the active method');
    lTarget.Gate.Release.SetEvent;
    Check(lTarget.Handle.WaitAndUnsubscribe(5000));
  finally
    lTarget.Gate.Release.SetEvent;
    lWorker.Free;
    AutoUnsubscribe(lTarget);
    lTarget.Gate.Free;
    lTarget.Free;
    maxSetAsyncScheduler(lPrevious);
    lBus.Clear;
  end;
end;

procedure TTestShutdown.AttributedRebind;
var
  lOld: ImaxSubscription;
  lTarget: TGroupReceiver;
begin
  lTarget := TGroupReceiver.Create;
  try
    lOld := AutoSubscribeWaitable(lTarget);
    Check(lOld.IsActive);
    lTarget.Handle := AutoSubscribeWaitable(lTarget);
    Check(not lOld.IsActive, 'Old registration still active');
    Check(lOld.WaitAndUnsubscribe(0));
    Check(lTarget.Handle.IsActive);
    AutoUnsubscribe(lTarget);
    Check(not lTarget.Handle.IsActive);
    Check(lTarget.Handle.WaitAndUnsubscribe(0));
  finally
    AutoUnsubscribe(lTarget);
    lTarget.Free;
  end;
end;

procedure TTestShutdown.AttributedSelfWait;
var
  lTarget: TFirstReceiver;
  lWatch: TStopwatch;
  lWorker: TThread;
begin
  lTarget := TFirstReceiver.Create;
  lTarget.First := TTestGate.Create;
  lWorker := NewTestWorker(procedure begin maxBus.PostNamed('group.first'); end);
  try
    lTarget.Handle := AutoSubscribeWaitable(lTarget);
    lWorker.Start;
    Check(lTarget.First.Started.WaitFor(5000) = wrSignaled);
    lTarget.Joined := True;
    lWatch := TStopwatch.StartNew;
    maxBus.PostNamed('group.self');
    Check(not lTarget.Joined, 'Self-wait reported idle');
    Check(lWatch.ElapsedMilliseconds < 3000, 'Self-wait blocked on a sibling');
    lTarget.First.Release.SetEvent;
    Check(lTarget.Handle.WaitAndUnsubscribe(5000));
  finally
    lTarget.First.Release.SetEvent;
    lWorker.Free;
    AutoUnsubscribe(lTarget);
    lTarget.First.Free;
    lTarget.Free;
  end;
end;

procedure TTestShutdown.AttributedBudget;
var
  lTarget: TFirstReceiver;
  lFirst, lSecond, lRelease: TThread;
  lWatch: TStopwatch;
begin
  lTarget := TFirstReceiver.Create;
  lTarget.First := TTestGate.Create;
  lTarget.Gate := TTestGate.Create;
  lFirst := NewTestWorker(procedure begin maxBus.PostNamed('group.first'); end);
  lSecond := NewTestWorker(procedure begin maxBus.PostNamed('group.active'); end);
  lRelease := NewTestWorker(
    procedure
    begin
      lTarget.First.Done.WaitFor(5000);
      TThread.Sleep(700);
      lTarget.First.Release.SetEvent;
    end);
  try
    lTarget.Handle := AutoSubscribeWaitable(lTarget);
    lFirst.Start;
    lSecond.Start;
    lRelease.Start;
    Check(lTarget.First.Started.WaitFor(5000) = wrSignaled);
    Check(lTarget.Gate.Started.WaitFor(5000) = wrSignaled);
    lWatch := TStopwatch.StartNew;
    lTarget.First.Done.SetEvent;
    Check(not lTarget.Handle.WaitAndUnsubscribe(1100));
    Check(lWatch.ElapsedMilliseconds >= 1000, 'Wait returned before the deadline');
    Check(lWatch.ElapsedMilliseconds < 1550, 'Second member received a fresh budget');
  finally
    lTarget.First.Done.SetEvent;
    lTarget.First.Release.SetEvent;
    lTarget.Gate.Release.SetEvent;
    lRelease.Free;
    lFirst.Free;
    lSecond.Free;
    AutoUnsubscribe(lTarget);
    lTarget.Gate.Free;
    lTarget.First.Free;
    lTarget.Free;
  end;
end;

procedure TTestShutdown.DistinctReceivers;
var
  lLeft, lRight: TGroupReceiver;
  lFirst, lSecond: ImaxSubscription;
begin
  lLeft := TGroupReceiver.Create;
  lRight := nil;
  try
    lRight := TGroupReceiver.Create;
    lFirst := AutoSubscribeWaitable(lLeft);
    lSecond := AutoSubscribeWaitable(lRight);
    maxBus.PostNamed('group.self');
    CheckEquals(1, lLeft.Hits);
    CheckEquals(1, lRight.Hits);
    AutoUnsubscribe(lLeft);
    Check(not lFirst.IsActive and lSecond.IsActive);
    maxBus.PostNamed('group.self');
    CheckEquals(1, lLeft.Hits);
    CheckEquals(2, lRight.Hits);
    Check(lSecond.WaitAndUnsubscribe(0));
    CheckEquals(0, lLeft.HashCalls + lRight.HashCalls);
    CheckEquals(0, lLeft.EqualityCalls + lRight.EqualityCalls);
  finally
    lFirst := nil;
    lSecond := nil;
    lRight.Free;
    lLeft.Free;
  end;
end;

procedure TTestShutdown.AttributedLateRelease;
var
  lTarget: TGroupReceiver;
  lHandle: ImaxSubscription;
  i: Integer;
begin
  for i := 1 to 2 do
  begin
    lTarget := TGroupReceiver.Create;
    try
      lHandle := AutoSubscribeWaitable(lTarget);
      if i = 1 then
        Check(lHandle.WaitAndUnsubscribe(0))
      else
        AutoUnsubscribe(lTarget);
      // Any virtual call here would be unsafe after the receiver is freed.
      lTarget.HashCalls := 0;
      lHandle.Unsubscribe;
      CheckEquals(0, lTarget.HashCalls, 'Detached handle hashed the receiver');
    finally
      lTarget.Free;
    end;
    Check(lHandle.WaitAndUnsubscribe(0));
    lHandle := nil;
  end;
end;

procedure TTestShutdown.AttributedRelease;
var
  lTarget: TGroupReceiver;

  procedure BindAndRelease;
  var
    lHandle: ImaxSubscription;
  begin
    lHandle := AutoSubscribeWaitable(lTarget);
    Check(lHandle.IsActive);
  end;

begin
  lTarget := TGroupReceiver.Create;
  try
    // Finish the scope so the compiler also releases any temporary interface.
    BindAndRelease;
    maxBus.PostNamed('group.self');
    CheckEquals(0, lTarget.Hits, 'Final release left methods registered');
  finally
    AutoUnsubscribe(lTarget);
    lTarget.Free;
  end;
end;

procedure TDeferredReceiver.Receive(const aValue: Integer);
begin
  Inc(Hits);
end;

procedure TTestShutdown.CancelAttributed;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lTarget: TDeferredReceiver;
  lPrevious: IEventNexusScheduler;
begin
  lPrevious := maxGetAsyncScheduler;
  lHeld := THeldScheduler.Create;
  lBus := maxBus;
  lBus.Clear;
  lTarget := TDeferredReceiver.Create;
  try
    maxSetAsyncScheduler(lHeld);
    AutoSubscribe(lTarget);
    maxBusObj(lBus).Post<Integer>(17);
    CheckEquals(1, lHeld.Queue.Count);
    AutoUnsubscribe(lTarget);
    lHeld.Drain;
    CheckEquals(0, lTarget.Hits);
  finally
    AutoUnsubscribe(lTarget);
    lTarget.Free;
    maxSetAsyncScheduler(lPrevious);
    lBus.Clear;
  end;
end;

procedure TTestShutdown.CancelNamedReplay;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lSub: ImaxSubscription;
  lHits: Integer;
begin
  lHits := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  maxBusObj(lBus).EnableStickyNamed('held', True);
  lBus.PostNamed('held');
  lSub := lBus.SubscribeNamed('held',
    procedure
    begin
      Inc(lHits);
    end, TmaxDelivery.Async);
  CheckEquals(1, lHeld.Queue.Count);
  Check(lSub.WaitAndUnsubscribe(0));
  lHeld.Drain;
  CheckEquals(0, lHits);
end;

procedure TTestShutdown.CheckActive(aMode: TmaxDelivery; aConcurrent: Boolean);
var
  lBus: ImaxBus;
  lSub: ImaxSubscription;
  lGate: TTestGate;
  lPost, lWait: TThread;
  lJoined: Boolean;
  lHits: Integer;
begin
  lHits := 0;
  lJoined := False;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lGate := TTestGate.Create;
  lWait := nil;
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      TInterlocked.Increment(lHits);
      lGate.Started.SetEvent;
      lGate.Release.WaitFor(15000);
    end, aMode);
  lPost := NewTestWorker(
    procedure
    begin
      maxBusObj(lBus).Post<Integer>(1);
    end);
  try
    lPost.Start;
    Check(lGate.Started.WaitFor(5000) = wrSignaled);
    if aConcurrent then
    begin
      lWait := NewTestWorker(
        procedure
        begin
          lJoined := lSub.WaitAndUnsubscribe(5000);
        end);
      lWait.Start;
    end;
    Check(not lSub.WaitAndUnsubscribe(0));
    Check(not lSub.IsActive);
    Check(not lSub.WaitAndUnsubscribe(10));
    lGate.Release.SetEvent;
    Check(lSub.WaitAndUnsubscribe(5000));
    if aConcurrent then
    begin
      lWait.WaitFor;
      Check(lJoined);
    end;
    maxBusObj(lBus).Post<Integer>(2);
    CheckEquals(1, lHits);
  finally
    lGate.Release.SetEvent;
    lPost.Free;
    lWait.Free;
    lSub.WaitAndUnsubscribe(5000);
    lGate.Free;
  end;
end;

procedure TTestShutdown.ActiveTimeoutAndRetry;
begin
  CheckActive(Posting, False);
end;

procedure TTestShutdown.ConcurrentWaiters;
begin
  CheckActive(Posting, True);
end;

procedure TTestShutdown.AsyncCompletion;
begin
  CheckActive(TmaxDelivery.Async, True);
end;

procedure TTestShutdown.HeldMainAndMailbox;
var
  lHeld: THeldScheduler;
  lBus: ImaxBus;
  lMailbox: ImaxMailbox;
  lSubs: array[1..4] of ImaxSubscription;
  lHits: Integer;
begin
  lHits := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lMailbox := TmaxMailbox.Create;
  lSubs[1] := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      Inc(lHits);
    end, TmaxDelivery.Main);
  lSubs[2] := maxBusObj(lBus).SubscribeIn<Integer>(lMailbox,
    procedure(const aValue: Integer)
    begin
      Inc(lHits);
    end);
  lSubs[3] := lBus.SubscribeNamed('shutdown',
    procedure
    begin
      Inc(lHits);
    end, TmaxDelivery.Async);
  maxSetMainThreadPolicy(DegradeToAsync);
  try
    RunTestWorker(
      procedure
      begin
        maxBusObj(lBus).Post<Integer>(1);
        lBus.PostNamed('shutdown');
      end);
    maxBusObj(lBus).EnableSticky<string>(True);
    maxBusObj(lBus).Post<string>('cached');
    lSubs[4] := maxBusObj(lBus).Subscribe<string>(
      procedure(const aValue: string)
      begin
        Inc(lHits);
      end, TmaxDelivery.Async);
    CheckEquals(3, lHeld.Queue.Count);
    CheckEquals(1, lMailbox.PendingCount);
    Check(lSubs[1].WaitAndUnsubscribe(0));
    Check(lSubs[2].WaitAndUnsubscribe(0));
    lSubs[3].Unsubscribe;
    Check(lSubs[3].WaitAndUnsubscribe(0));
    Check(lSubs[4].WaitAndUnsubscribe(0));
    lHeld.Drain;
    lMailbox.PumpAll;
    CheckEquals(0, lHits);
  finally
    maxSetMainThreadPolicy(DegradeToPosting);
  end;
end;

procedure TTestShutdown.SelfUnsubscribe;
var
  lBus: ImaxBus;
  s1, s2: ImaxSubscription;
  lJoined: Boolean;
  lHits: Integer;
  lWatch: TStopwatch;
begin
  lJoined := True;
  lHits := 0;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  s1 := lBus.SubscribeNamed('self',
    procedure
    begin
      lJoined := s1.WaitAndUnsubscribe(5000);
    end);
  s2 := lBus.SubscribeNamed('self',
    procedure
    begin
      Inc(lHits);
    end);
  try
    lWatch := TStopwatch.StartNew;
    lBus.PostNamed('self');
    Check(lWatch.ElapsedMilliseconds < 3000, 'Self-wait exhausted the timeout');
    Check(not lJoined);
    Check(s1.WaitAndUnsubscribe(0));
    lBus.PostNamed('self');
    CheckEquals(2, lHits);
  finally
    s1 := nil;
    s2.Unsubscribe;
  end;
end;

procedure TTestShutdown.ReentrantFailure;
var
  lBus: ImaxBus;
  lOuter, lInner: ImaxSubscription;
  lJoined, lFailed: Boolean;
  lWatch: TStopwatch;
begin
  lJoined := True;
  lFailed := False;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lOuter := lBus.SubscribeNamed('outer',
    procedure
    begin
      lBus.PostNamed('inner');
      raise Exception.Create('expected outer failure');
    end);
  lInner := lBus.SubscribeNamed('inner',
    procedure
    begin
      lJoined := lOuter.WaitAndUnsubscribe(5000);
    end);
  try
    lWatch := TStopwatch.StartNew;
    try
      lBus.PostNamed('outer');
    except
      on EmaxDispatchError do
        lFailed := True;
    end;
    Check(lWatch.ElapsedMilliseconds < 3000, 'Nested wait exhausted the timeout');
    Check(lFailed and not lJoined);
    Check(lOuter.WaitAndUnsubscribe(0));
  finally
    lOuter := nil;
    lInner.Unsubscribe;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestShutdown);

end.
