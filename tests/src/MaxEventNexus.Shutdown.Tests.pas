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
