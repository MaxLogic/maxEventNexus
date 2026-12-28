unit MaxEventNexus.BusLifetime.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.DeferredReset.Tests, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestBusLifetime = class(TmaxTestCase)
  published
    procedure HandlesOutliveOwner;
    procedure DelayedAndCoalescedTeardown;
    procedure MailboxAndScheduledTeardown;
    procedure RunningCallbackKeepsOwner;
    procedure MailboxCallbacksKeepOwner;
    procedure ManualOwnerStillDispatches;
    procedure ManualCloseWaitsForRunningCallback;
  end;

implementation

type
  TObservedBus = class(TmaxBus)
  public
    Destroyed: PInteger;
    destructor Destroy; override;
  end;

destructor TObservedBus.Destroy;
begin
  if Destroyed <> nil then
    TInterlocked.Increment(Destroyed^);
  inherited;
end;

procedure CreateBus(out aBus: ImaxBus; const aScheduler: IEventNexusScheduler; var aDestroyed: Integer);
var
  lBus: TObservedBus;
begin
  aDestroyed := 0;
  lBus := TObservedBus.Create(aScheduler);
  lBus.Destroyed := @aDestroyed;
  aBus := lBus;
end;

procedure TTestBusLifetime.HandlesOutliveOwner;
var
  lBus: ImaxBus;
  lDestroyed: Integer;
  lSubs: TArray<ImaxSubscription>;
  lSub: ImaxSubscription;
begin
  CreateBus(lBus, TmaxRawThreadScheduler.Create, lDestroyed);
  SetLength(lSubs, 3);
  maxBusObj(lBus).SetPolicyFor<Integer>(Default(TmaxQueuePolicy));
  lSubs[0] := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      raise Exception.Create('unexpected typed');
    end);
  lSubs[1] := lBus.SubscribeNamed('end.one',
    procedure
    begin
      raise Exception.Create('unexpected named');
    end);
  lSubs[2] := maxBusObj(lBus).SubscribeNamedWildcard('end.*',
    procedure
    begin
      raise Exception.Create('unexpected wildcard');
    end);
  lBus := nil;
  CheckEquals(1, lDestroyed);
  for lSub in lSubs do
  begin
    Check(not lSub.IsActive, 'Subscription remained active after bus destruction');
    lSub.Unsubscribe;
    Check(lSub.WaitAndUnsubscribe(0));
  end;
  lSubs := nil;
end;

procedure TTestBusLifetime.DelayedAndCoalescedTeardown;
var
  lBus: ImaxBus;
  lScheduler: IEventNexusScheduler;
  lDestroyed, lHits: Integer;
  lDelay, lLong: ImaxDelayedPost;
  lSub: ImaxSubscription;
begin
  lHits := 0;
  lScheduler := THeldScheduler.Create;
  CreateBus(lBus, lScheduler, lDestroyed);
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      Inc(lHits);
    end);
  maxBusObj(lBus).EnableCoalesceOf<Integer>(
    function(const aValue: Integer): string
    begin
      Result := 'one';
    end, 10000);
  maxBusObj(lBus).Post<Integer>(1);
  lDelay := maxBusObj(lBus).PostDelayed<Integer>(2, 20);
  lLong := lBus.PostDelayedNamed('late', High(Cardinal));
  CheckEquals(3, (lScheduler as THeldScheduler).Queue.Count);
  lBus := nil;
  CheckEquals(1, lDestroyed);
  Check(not lSub.IsActive);
  Check(not lDelay.IsPending);
  Check(not lLong.Cancel);
  (lScheduler as THeldScheduler).Drain;
  Check(not lDelay.Cancel);
  Check(not lLong.IsPending);
  CheckEquals(0, lHits);
end;

procedure QueueTracked(const aBus: ImaxBus; var aReleased: Integer);
var
  lPayload: IInterface;
begin
  lPayload := TTrackedEvent.Create(aReleased);
  maxBusObj(aBus).Post<IInterface>(lPayload);
end;

procedure TTestBusLifetime.MailboxAndScheduledTeardown;
var
  lBus, lPeer: ImaxBus;
  lScheduler: IEventNexusScheduler;
  lMailbox: ImaxMailbox;
  lHits, lReleased, lDestroyed: Integer;
  lSubs: array[1..5] of ImaxSubscription;
begin
  lHits := 0;
  lReleased := 0;
  lScheduler := THeldScheduler.Create;
  lMailbox := TmaxMailbox.Create;
  CreateBus(lBus, lScheduler, lDestroyed);
  lPeer := TmaxBus.Create(lScheduler);
  lSubs[1] := maxBusObj(lBus).SubscribeIn<IInterface>(lMailbox,
    procedure(const aValue: IInterface)
    begin
      Inc(lHits, 10);
    end);
  lSubs[2] := maxBusObj(lBus).Subscribe<IInterface>(
    procedure(const aValue: IInterface)
    begin
      Inc(lHits, 10);
    end, Async);
  lSubs[3] := maxBusObj(lBus).SubscribeNamedIn('test', lMailbox,
    procedure
    begin
      Inc(lHits, 10);
    end);
  lSubs[4] := maxBusObj(lBus).SubscribeNamedWildcard('t*',
    procedure
    begin
      Inc(lHits, 10);
    end, Async);
  lSubs[5] := maxBusObj(lPeer).SubscribeNamedIn('test', lMailbox,
    procedure
    begin
      Inc(lHits);
    end);
  QueueTracked(lBus, lReleased);
  lBus.PostNamed('test');
  lPeer.PostNamed('test');
  CheckEquals(3, lMailbox.PendingCount);
  CheckEquals(2, (lScheduler as THeldScheduler).Queue.Count);
  lBus := nil;
  CheckEquals(1, lDestroyed);
  Check(not (lSubs[1].IsActive or lSubs[2].IsActive or lSubs[3].IsActive or lSubs[4].IsActive));
  (lScheduler as THeldScheduler).Drain;
  CheckEquals(1, lMailbox.PumpAll);
  CheckEquals(1, lReleased);
  CheckEquals(1, lHits);
  Check(lSubs[5].IsActive);
  lMailbox.Close;
end;

procedure TTestBusLifetime.RunningCallbackKeepsOwner;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lScheduler: IEventNexusScheduler;
  lDestroyed, lInside: Integer;
  lSub: ImaxSubscription;
begin
  lHeld := THeldScheduler.Create;
  lScheduler := lHeld;
  CreateBus(lBus, lScheduler, lDestroyed);
  lInside := -1;
  lSub := lBus.SubscribeNamed('drop',
    procedure
    begin
      lBus := nil;
      lInside := lDestroyed;
    end, Async);
  lBus.PostNamed('drop');
  lHeld.Drain;
  CheckEquals(0, lInside);
  CheckEquals(1, lDestroyed);
  Check(not lSub.IsActive);
end;

procedure TTestBusLifetime.MailboxCallbacksKeepOwner;
var
  lBus: ImaxBus;
  lMailbox: ImaxMailbox;
  lDestroyed, lInside: Integer;
  lSub: ImaxSubscription;
begin
  lMailbox := TmaxMailbox.Create;
  CreateBus(lBus, TmaxRawThreadScheduler.Create, lDestroyed);
  lInside := -1;
  lSub := maxBusObj(lBus).SubscribeIn<Integer>(lMailbox,
    procedure(const aValue: Integer)
    begin
      lBus := nil;
      lInside := lDestroyed;
    end);
  maxBusObj(lBus).Post<Integer>(7);
  Check(lMailbox.PumpOne(0));
  CheckEquals(0, lInside);
  CheckEquals(1, lDestroyed);
  Check(not lSub.IsActive);

  CreateBus(lBus, TmaxRawThreadScheduler.Create, lDestroyed);
  lInside := -1;
  lSub := maxBusObj(lBus).SubscribeNamedIn('drop', lMailbox,
    procedure
    begin
      lBus := nil;
      lInside := lDestroyed;
    end);
  lBus.PostNamed('drop');
  Check(lMailbox.PumpOne(0));
  CheckEquals(0, lInside);
  CheckEquals(1, lDestroyed);
  Check(not lSub.IsActive);
end;

procedure TTestBusLifetime.ManualOwnerStillDispatches;
var
  lBus: TmaxBus;
  lHeld: THeldScheduler;
  lScheduler: IEventNexusScheduler;
  lSub: ImaxSubscription;
  lHits: Integer;
begin
  lHits := 0;
  lHeld := THeldScheduler.Create;
  lScheduler := lHeld;
  lBus := TmaxBus.Create(lScheduler);
  try
    lSub := lBus.SubscribeNamed('manual',
      procedure
      begin
        Inc(lHits);
      end, Async);
    lBus.PostNamed('manual');
    lHeld.Drain;
    CheckEquals(1, lHits);
    lBus.PostNamed('manual');
  finally
    lBus.Free;
  end;
  Check(not lSub.IsActive);
  lHeld.Drain;
  CheckEquals(1, lHits);
end;

procedure TTestBusLifetime.ManualCloseWaitsForRunningCallback;
var
  lBus: TmaxBus;
  lScheduler: IEventNexusScheduler;
  lSub: ImaxSubscription;
  lGate: TTestGate;
  lWorker, lCloser: TThread;
  lDeadline: UInt64;
begin
  lScheduler := THeldScheduler.Create;
  lBus := TmaxBus.Create(lScheduler);
  lGate := TTestGate.Create;
  lCloser := nil;
  lWorker := nil;
  try
    lSub := lBus.SubscribeNamed('busy',
      procedure
      begin
        lGate.Started.SetEvent;
        lGate.Release.WaitFor(15000);
      end, Async);
    lBus.PostNamed('busy');
    lWorker := NewTestWorker(
      procedure
      begin
        (lScheduler as THeldScheduler).Drain;
      end);
    lWorker.Start;
    Check(lGate.Started.WaitFor(5000) = wrSignaled);
    lCloser := NewTestWorker(
      procedure
      begin
        lBus.Free;
        lGate.Done.SetEvent;
      end);
    lCloser.Start;
    lDeadline := TThread.GetTickCount64 + 5000;
    while lSub.IsActive and (TThread.GetTickCount64 < lDeadline) do
      TThread.Yield;
    Check(not lSub.IsActive);
    Check(lGate.Done.WaitFor(200) = wrTimeout, 'Free returned while the worker was held');
    lGate.Release.SetEvent;
    Check(lGate.Done.WaitFor(5000) = wrSignaled);
    lWorker.WaitFor;
    Check(lWorker.FatalException = nil);
  finally
    lGate.Release.SetEvent;
    lWorker.Free;
    if lCloser = nil then
      lBus.Free;
    lCloser.Free;
    lGate.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestBusLifetime);

end.
