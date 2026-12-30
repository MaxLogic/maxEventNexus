unit MaxEventNexus.OrderedDispatch.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.MaxAsync, maxLogic.EventNexus.Threading.RawThread, maxLogic.EventNexus.Threading.TTask,
  MaxEventNexus.DeferredReset.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestAsyncLane = class(TmaxTestCase)
  private
    procedure ProducersStayOrdered(const aScheduler: IEventNexusScheduler);
    procedure ParallelLosesNothing(const aScheduler: IEventNexusScheduler);
    procedure PartialRejection(aMode: TmaxDelivery);
    procedure ReplayComesFirst(const aScheduler: IEventNexusScheduler);
    procedure BusReleaseStops(aMode: TmaxDelivery; aPosts: Integer);
    procedure SchedulerSwapMoves(aMode: TmaxDelivery);
    procedure HandlerFailureKeepsRunning(aMode: TmaxDelivery);
    procedure FailingReleaseKeepsRunning(aMode: TmaxDelivery);
  published
    procedure OneScheduledTaskDrainsTheBacklog;
    procedure ProducersStayOrderedOnTTask;
    procedure ProducersStayOrderedOnMaxAsync;
    procedure ProducersStayOrderedOnRawThread;
    procedure SubmissionFailureReachesThePoster;
    procedure PartialRejectionReachesThePoster;
    procedure PartialParallelRejectionReachesThePoster;
    procedure RejectionAfterAYieldReachesTheHook;
    procedure LongHandlerGivesUpItsWorker;
    procedure InlineSchedulerKeepsOrder;
    procedure MixedDeliveryKeepsPostOrder;
    procedure ClearReleasesWaitingPayloads;
    procedure BusReleaseStopsTheBacklog;
    procedure BusReleaseStopsParallelLanes;
    procedure ReleasedBusRejectsAQueuedLane;
    procedure SchedulerSwapMovesTheBacklog;
    procedure UnsubscribeSkipsTheBacklog;
    procedure HandlerFailureKeepsTheLaneRunning;
    procedure ClearedStatsStartFromZero;
    procedure SlowSubscriberDelaysNobodyElse;
    procedure ManySubscribersShareAFewWorkers;
    procedure ParallelHandlersOverlap;
    procedure ParallelLosesNothingOnTTask;
    procedure ParallelLosesNothingOnMaxAsync;
    procedure ParallelLosesNothingOnRawThread;
    procedure ParallelUnsubscribeWaitsForEveryHandler;
    procedure ClearReleasesWaitingParallelPayloads;
    procedure ReplayComesFirstOnTTask;
    procedure ReplayComesFirstOnMaxAsync;
    procedure SlowMainNeverDelaysAsync;
    procedure BusReleaseStopsAParallelBacklog;
    procedure SchedulerSwapMovesAParallelBacklog;
    procedure HandlerFailureKeepsAParallelLaneRunning;
    procedure ClearReleasesTheLaneOfARemovedSubscriber;
    procedure RefusalAfterAHandlerErrorSkipsTheLanes;
    procedure QueuedRefusalLeavesTheLanesAlone;
    procedure PosterSeesOnlyItsOwnRejections;
    procedure RejectedReplayIsNeverThePostersError;
    procedure ReplayNeverRepeatsAnEvent;
    procedure SubscribingDestructorGetsTheEventOnce;
    procedure ReleasedBusForgetsAFreedLane;
    procedure FirstStickyPostReachesAJoiningSubscriber;
    procedure FailingReleaseKeepsTheLaneRunning;
    procedure FailingReleaseKeepsAParallelLaneRunning;
    procedure WaitingValuesMoveWithoutACopy;
    procedure WaitingValuesKeepTheirResources;
    procedure RefusalAfterABackgroundErrorSkipsTheLanes;
    procedure RejectionNamesThePlaceInThePost;
  end;

  [TestFixture]
  TTestTopicClaim = class(TmaxTestCase)
  published
    procedure ContendedPostsNeverOverlap;
    procedure SelfRemovalKeepsTheRunningClosure;
    procedure ClearDuringDispatchKeepsTheRunningClosure;
    procedure ClearInAHandlerLeavesNoCounts;
    procedure SubscriberChurnLosesNothing;
    procedure NewAsyncSubscriberNeverRunsInline;
    procedure EarlierAsyncSubscriberMissesNothing;
    procedure EmptyTopicAcceptsDuringSubscribe;
    procedure ClearNeverReentersAHandler;
    procedure FailingStickyReleaseKeepsTheTopicOpen;
    procedure FailingQueuedReleaseKeepsTheTopicOpen;
    procedure ClearChurnReleasesEverything;
  end;

  [TestFixture]
  TTestAttributedLane = class(TmaxTestCase)
  private
    procedure RunWithScheduler(const aScheduler: IEventNexusScheduler; const aTest: TProc<ImaxBus>);
  published
    procedure AsyncMethodKeepsPostOrder;
    procedure ParallelMethodOverlaps;
    procedure ExplicitHandlersRunFirst;
    procedure RegistryChangesReachTheNextPost;
    procedure ClearCancelsWaitingMethods;
    procedure FreedReceiverIsSkipped;
  end;

implementation

const
  cWaitMs = 30000;

type
  TInlineScheduler = class(TInterfacedObject, IEventNexusScheduler)
  public
    Failing: Boolean;
    RejectNext: Integer;
    // Runs once, inside the next rejected call.
    OnReject: TProc;
    procedure RunAsync(const aProc: TmaxProc); virtual;
    procedure RunDelayed(const aProc: TmaxProc; aDelayUs: Integer);
    procedure RunOnMain(const aProc: TmaxProc);
    function IsMainThread: Boolean;
  end;

  TDiscardingScheduler = class(TInlineScheduler)
  public
    procedure RunAsync(const aProc: TmaxProc); override;
  end;

// Keeps one accepted task until the test runs it.
  TStoringScheduler = class(TInlineScheduler)
  public
    Pending: TmaxProc;
    procedure RunAsync(const aProc: TmaxProc); override;
    procedure Drain;
  end;

// Runs one action when its last reference goes away.
  TLeavingEvent = class(TInterfacedObject)
  private
    fAction: TProc;
  public
    constructor Create(const aAction: TProc);
    destructor Destroy; override;
  end;

constructor TLeavingEvent.Create(const aAction: TProc);
begin
  inherited Create;
  fAction := aAction;
end;

destructor TLeavingEvent.Destroy;
begin
  if Assigned(fAction) then
    fAction();
  inherited;
end;

procedure TStoringScheduler.RunAsync(const aProc: TmaxProc);
begin
  if Failing then
    raise EInvalidOpException.Create('scheduler rejected the work');
  if Assigned(Pending) then
    raise EInvalidOpException.Create('expected one task per lane');
  Pending := aProc;
end;

procedure TStoringScheduler.Drain;
var
  lTask: TmaxProc;
begin
  while Assigned(Pending) do
  begin
    lTask := Pending;
    Pending := nil;
    lTask();
  end;
end;

procedure TDiscardingScheduler.RunAsync(const aProc: TmaxProc);
begin
  // The caller only counts direct calls.
end;

procedure TInlineScheduler.RunAsync(const aProc: TmaxProc);
var
  lAction: TProc;
begin
  Dec(RejectNext);
  if Failing or (RejectNext >= 0) then
  begin
    lAction := OnReject;
    OnReject := nil;
    if Assigned(lAction) then
      lAction();
    raise EInvalidOpException.Create('scheduler rejected the work');
  end;
  aProc();
end;

procedure TInlineScheduler.RunDelayed(const aProc: TmaxProc; aDelayUs: Integer);
begin
  RunAsync(aProc);
end;

procedure TInlineScheduler.RunOnMain(const aProc: TmaxProc);
begin
  RunAsync(aProc);
end;

function TInlineScheduler.IsMainThread: Boolean;
begin
  Result := False;
end;

procedure PostRange(const aBus: ImaxBus; aFirst, aLast: Integer);
var
  i: Integer;
begin
  for i := aFirst to aLast do
    maxBusObj(aBus).Post<Integer>(i);
end;

function CountPostErrors(const aBus: ImaxBus): Integer;
begin
  Result := 0;
  try
    PostRange(aBus, 1, 1);
  except
    on e: EmaxDispatchError do
      Result := Length(e.Details);
  end;
end;

procedure PostPayload(const aBus: ImaxBus; var aReleased: Integer);
var
  lPayload: IInterface;
begin
  lPayload := TTrackedEvent.Create(aReleased);
  maxBusObj(aBus).Post<IInterface>(lPayload);
end;

function CountReached(var aCounter: Integer; aExpected: Integer): Boolean;
var
  lStart: UInt64;
begin
  lStart := TThread.GetTickCount64;
  while (TInterlocked.CompareExchange(aCounter, 0, 0) < aExpected) and (TThread.GetTickCount64 - lStart < cWaitMs) do
    TThread.Sleep(1);
  Result := TInterlocked.CompareExchange(aCounter, 0, 0) = aExpected;
end;

// Separate factories give each closure its own copy of the index.
function NewIndexedWorker(aIndex: Integer; const aWork: TProc<Integer>): TThread;
begin
  Result := NewTestWorker(
    procedure
    begin
      aWork(aIndex);
    end);
end;

function IndexedHandler(aIndex: Integer; const aAction: TProc<Integer, Integer>): TmaxProcOf<Integer>;
begin
  Result :=
    procedure(const aValue: Integer)
    begin
      aAction(aIndex, aValue);
    end;
end;

// Spins, because these tests need the next step to follow at once.
procedure SpinUntil(var aCounter: Integer; aMinimum: Integer);
var
  lStart: UInt64;
begin
  lStart := TThread.GetTickCount64;
  while TInterlocked.CompareExchange(aCounter, 0, 0) < aMinimum do
  begin
    if TThread.GetTickCount64 - lStart > cWaitMs then
      raise EInvalidOpException.Create('The expected call never came');
    TThread.SpinWait(5);
  end;
end;

function StartWorkers(aCount: Integer; const aWork: TProc<Integer>): TObjectList<TThread>;
var
  i: Integer;
begin
  Result := TObjectList<TThread>.Create(True);
  for i := 0 to aCount - 1 do
    Result.Add(NewIndexedWorker(i, aWork));
  for i := 0 to aCount - 1 do
    Result[i].Start;
end;

procedure FinishWorkers(aWorkers: TObjectList<TThread>);
var
  lFailed: Boolean;
  lWorker: TThread;
begin
  lFailed := False;
  for lWorker in aWorkers do
  begin
    lWorker.WaitFor;
    lFailed := lFailed or (lWorker.FatalException <> nil);
  end;
  aWorkers.Free;
  Assert.IsFalse(lFailed, 'Test worker failed');
end;

function CountingHandler(var aHits: Integer): TmaxProcOf<IInterface>;
var
  lHits: PInteger;
begin
  lHits := @aHits;
  Result :=
    procedure(const aValue: IInterface)
    begin
      TInterlocked.Increment(lHits^);
    end;
end;

// Stays inside its first call until the bus reference is gone.
function SlowHandler(var aEntered, aFinished: Integer): TmaxProcOf<Integer>;
var
  lEntered, lFinished: PInteger;
begin
  lEntered := @aEntered;
  lFinished := @aFinished;
  Result :=
    procedure(const aValue: Integer)
    begin
      TInterlocked.Increment(lEntered^);
      SpinUntil(lEntered^, 2);
      TInterlocked.Increment(lFinished^);
    end;
end;

{ TTestAsyncLane }

procedure TTestAsyncLane.OneScheduledTaskDrainsTheBacklog;
const
  cPosts = 100;
var
  i, lSteps: Integer;
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lNext: array[0..3] of Integer;
  lSeen: TList<Integer>;
  lSubs: TArray<ImaxSubscription>;
begin
  lSeen := TList<Integer>.Create;
  try
    lHeld := THeldScheduler.Create;
    lBus := TmaxBus.Create(lHeld);
    SetLength(lSubs, 4);
    for i := 0 to High(lSubs) do
      lSubs[i] := maxBusObj(lBus).Subscribe<Integer>(IndexedHandler(i,
        procedure(aIndex, aValue: Integer)
        begin
          lSeen.Add(aValue * 10 + aIndex);
        end), TmaxDelivery.Async);
    PostRange(lBus, 0, cPosts - 1);
    CheckEquals(1, lHeld.Queue.Count);
    lSteps := 0;
    while lHeld.Queue.Count > 0 do
    begin
      lHeld.Step;
      Inc(lSteps);
    end;
    // A busy machine can use up a few time slices.
    Check(lSteps < cPosts div 4, Format('%d tasks served the backlog', [lSteps]));
    CheckEquals(cPosts * Length(lSubs), lSeen.Count);
    FillChar(lNext, SizeOf(lNext), 0);
    for i := 0 to lSeen.Count - 1 do
    begin
      CheckEquals(lNext[lSeen[i] mod 10], lSeen[i] div 10, 'Every subscriber needs its events in post order');
      Inc(lNext[lSeen[i] mod 10]);
    end;
    PostRange(lBus, cPosts, cPosts);
    CheckEquals(1, lHeld.Queue.Count, 'An idle topic must schedule again');
    lHeld.Drain;
    CheckEquals((cPosts + 1) * Length(lSubs), lSeen.Count);
  finally
    lBus := nil;
    lSeen.Free;
  end;
end;

procedure TTestAsyncLane.ProducersStayOrdered(const aScheduler: IEventNexusScheduler);
const
  cPosts = 4000;
  cProducers = 4;
  cSubscribers = 3;
  cStride = 1000000;
type
  TLast = array[0..cProducers - 1] of Integer;
var
  i, j, lBad, lHits: Integer;
  lBus: ImaxBus;
  lInside: TArray<Integer>;
  lLast: TArray<TLast>;
  lSubs: TArray<ImaxSubscription>;
begin
  lBad := 0;
  lHits := 0;
  lBus := TmaxBus.Create(aScheduler);
  SetLength(lInside, cSubscribers);
  SetLength(lLast, cSubscribers);
  SetLength(lSubs, cSubscribers);
  for i := 0 to cSubscribers - 1 do
  begin
    for j := 0 to cProducers - 1 do
      lLast[i][j] := -1;
    lSubs[i] := maxBusObj(lBus).Subscribe<Integer>(IndexedHandler(i,
      procedure(aIndex, aValue: Integer)
      begin
        if TInterlocked.Increment(lInside[aIndex]) <> 1 then
          TInterlocked.Increment(lBad);
        if aValue mod cStride <> lLast[aIndex][aValue div cStride] + 1 then
          TInterlocked.Increment(lBad);
        lLast[aIndex][aValue div cStride] := aValue mod cStride;
        TInterlocked.Decrement(lInside[aIndex]);
        TInterlocked.Increment(lHits);
      end), TmaxDelivery.Async);
  end;
  FinishWorkers(StartWorkers(cProducers,
    procedure(aProducer: Integer)
    begin
      PostRange(lBus, aProducer * cStride, aProducer * cStride + cPosts - 1);
    end));
  Check(CountReached(lHits, cPosts * cProducers * cSubscribers), 'Deliveries were lost or duplicated');
  for i := 0 to cSubscribers - 1 do
    Check(lSubs[i].WaitAndUnsubscribe(cWaitMs));
  CheckEquals(0, lBad, 'Deliveries overlapped or changed order');
end;

procedure TTestAsyncLane.ProducersStayOrderedOnTTask;
begin
  ProducersStayOrdered(CreateTTaskScheduler);
end;

procedure TTestAsyncLane.ProducersStayOrderedOnMaxAsync;
begin
  ProducersStayOrdered(CreateMaxAsyncScheduler);
end;

procedure TTestAsyncLane.ProducersStayOrderedOnRawThread;
begin
  ProducersStayOrdered(TmaxRawThreadScheduler.Create);
end;

procedure TTestAsyncLane.SubmissionFailureReachesThePoster;
var
  lBus: ImaxBus;
  lHits: Integer;
  lScheduler: TInlineScheduler;
  lSubs: array[1..2] of ImaxSubscription;
begin
  lHits := 0;
  lScheduler := TInlineScheduler.Create;
  lBus := TmaxBus.Create(lScheduler);
  lSubs[1] := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      Inc(lHits);
    end, TmaxDelivery.Async);
  lSubs[2] := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      Inc(lHits);
    end, TmaxDelivery.Async);
  lScheduler.Failing := True;
  CheckEquals(2, CountPostErrors(lBus), 'Each undelivered subscriber needs its own error');
  CheckEquals(0, lHits);
  lScheduler.Failing := False;
  PostRange(lBus, 2, 2);
  CheckEquals(2, lHits, 'A rejected post must not block the topic');
end;

procedure TTestAsyncLane.PartialRejectionReachesThePoster;
begin
  PartialRejection(TmaxDelivery.Async);
end;

procedure TTestAsyncLane.PartialParallelRejectionReachesThePoster;
begin
  PartialRejection(TmaxDelivery.Parallel);
end;

procedure TTestAsyncLane.PartialRejection(aMode: TmaxDelivery);
var
  i, lAsyncErrors, lHits, lRejected: Integer;
  lBus: ImaxBus;
  lScheduler: TInlineScheduler;
  lSubs: array[0..2] of ImaxSubscription;
begin
  lAsyncErrors := 0;
  lScheduler := TInlineScheduler.Create;
  lBus := TmaxBus.Create(lScheduler);
  for i := 0 to High(lSubs) do
    lSubs[i] := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        Inc(lHits);
      end, aMode);
  maxSetAsyncErrorHandler(
    procedure(const aTopic: string; const aError: Exception)
    begin
      Inc(lAsyncErrors);
    end);
  try
    for lRejected := 1 to 3 do
    begin
      lHits := 0;
      lScheduler.RejectNext := lRejected;
      CheckEquals(lRejected, CountPostErrors(lBus), 'The poster must see every rejection');
      CheckEquals(3 - lRejected, lHits, 'Later subscribers must still run');
    end;
  finally
    maxSetAsyncErrorHandler(nil);
  end;
  CheckEquals(0, lAsyncErrors);
end;

procedure TTestAsyncLane.RejectionAfterAYieldReachesTheHook;
var
  i, lErrors, lHits: Integer;
  lBus: ImaxBus;
  lScheduler: TStoringScheduler;
  lSubs: array[0..1] of ImaxSubscription;
begin
  lErrors := 0;
  lHits := 0;
  lScheduler := TStoringScheduler.Create;
  lBus := TmaxBus.Create(lScheduler);
  for i := 0 to High(lSubs) do
    lSubs[i] := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        Inc(lHits);
        TThread.Sleep(50);
      end, TmaxDelivery.Async);
  maxSetAsyncErrorHandler(
    procedure(const aTopic: string; const aError: Exception)
    begin
      if aError is EmaxDispatchError then
        Inc(lErrors, Length(EmaxDispatchError(aError).Details));
    end);
  try
    PostRange(lBus, 1, 3);
    lScheduler.Failing := True;
    lScheduler.Drain;
    CheckEquals(1, lHits, 'The lane must yield after a slow handler');
    CheckEquals(5, lErrors, 'Every undelivered callback needs its own error');
    lScheduler.Failing := False;
    PostRange(lBus, 4, 4);
    lScheduler.Drain;
    CheckEquals(3, lHits, 'A rejected backlog must not block the topic');
    CheckEquals(5, lErrors);
  finally
    maxSetAsyncErrorHandler(nil);
  end;
end;

procedure TTestAsyncLane.LongHandlerGivesUpItsWorker;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lOrder: Integer;
  lSub: ImaxSubscription;
begin
  lOrder := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      lOrder := lOrder * 10 + aValue;
      TThread.Sleep(50);
    end, TmaxDelivery.Async);
  PostRange(lBus, 1, 3);
  lHeld.Step;
  CheckEquals(1, lOrder, 'A slow lane must return its worker between events');
  CheckEquals(1, lHeld.Queue.Count);
  lHeld.Drain;
  CheckEquals(123, lOrder);
end;

procedure TTestAsyncLane.InlineSchedulerKeepsOrder;
var
  lBus: ImaxBus;
  lOrder: Integer;
  lSub: ImaxSubscription;
begin
  lOrder := 0;
  lBus := TmaxBus.Create(TInlineScheduler.Create);
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      if aValue < 4 then
        PostRange(lBus, aValue + 1, aValue + 1);
      lOrder := lOrder * 10 + aValue;
      TThread.Sleep(20);
    end, TmaxDelivery.Async);
  PostRange(lBus, 1, 1);
  CheckEquals(1234, lOrder);
  lSub.Unsubscribe;
  lSub := nil;
end;

procedure TTestAsyncLane.MixedDeliveryKeepsPostOrder;
var
  lAsync, lBackground: ImaxSubscription;
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lOrder: Integer;
begin
  lOrder := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lAsync := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      lOrder := lOrder * 10 + aValue;
    end, TmaxDelivery.Async);
  PostRange(lBus, 1, 2);
  lBackground := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      lOrder := lOrder * 10 + aValue;
    end, TmaxDelivery.Background);
  PostRange(lBus, 3, 3);
  lBackground.Unsubscribe;
  PostRange(lBus, 4, 5);
  lHeld.Drain;
  CheckEquals(12345, lOrder);
end;

procedure TTestAsyncLane.ClearReleasesWaitingPayloads;
var
  i, lHits, lReleased: Integer;
  lBus: ImaxBus;
  lFresh, lSub: ImaxSubscription;
  lGate: TTestGate;
begin
  lHits := 0;
  lReleased := 0;
  lGate := TTestGate.Create;
  try
    lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
    lSub := maxBusObj(lBus).Subscribe<IInterface>(
      procedure(const aValue: IInterface)
      begin
        TInterlocked.Increment(lHits);
        lGate.Started.SetEvent;
        lGate.Release.WaitFor(cWaitMs);
      end, TmaxDelivery.Async);
    try
      for i := 1 to 100 do
        PostPayload(lBus, lReleased);
      Check(lGate.Started.WaitFor(cWaitMs) = wrSignaled);
      lBus.Clear;
      CheckEquals(99, lReleased, 'Clear must release every waiting payload and only those');
      lFresh := maxBusObj(lBus).Subscribe<IInterface>(
        procedure(const aValue: IInterface)
        begin
          lGate.Done.SetEvent;
        end, TmaxDelivery.Async);
      PostPayload(lBus, lReleased);
      Check(lGate.Done.WaitFor(cWaitMs) = wrSignaled, 'A cleared handler must not delay new subscribers');
    finally
      lGate.Release.SetEvent;
    end;
    Check(CountReached(lReleased, 101));
    CheckEquals(1, lHits);
    Check(lFresh.WaitAndUnsubscribe(cWaitMs));
    Check(lSub.WaitAndUnsubscribe(cWaitMs));
  finally
    lGate.Free;
  end;
end;

procedure TTestAsyncLane.BusReleaseStopsTheBacklog;
begin
  BusReleaseStops(TmaxDelivery.Async, 50);
end;

procedure TTestAsyncLane.BusReleaseStopsAParallelBacklog;
begin
  BusReleaseStops(TmaxDelivery.Parallel, 4 * TThread.ProcessorCount + 50);
end;

procedure TTestAsyncLane.BusReleaseStops(aMode: TmaxDelivery; aPosts: Integer);
var
  i, lHits, lReleased: Integer;
  lBus: ImaxBus;
  lGate: TTestGate;
  lSub: ImaxSubscription;
begin
  lHits := 0;
  lReleased := 0;
  lGate := TTestGate.Create;
  try
    lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
    lSub := maxBusObj(lBus).Subscribe<IInterface>(
      procedure(const aValue: IInterface)
      begin
        TInterlocked.Increment(lHits);
        lGate.Started.SetEvent;
        lGate.Release.WaitFor(cWaitMs);
      end, aMode);
    try
      for i := 1 to aPosts do
        PostPayload(lBus, lReleased);
      Check(lGate.Started.WaitFor(cWaitMs) = wrSignaled);
      lBus := nil;
    finally
      lGate.Release.SetEvent;
    end;
    Check(CountReached(lReleased, aPosts), 'An abandoned bus must release its backlog');
    Check(lSub.WaitAndUnsubscribe(cWaitMs));
    if aMode = TmaxDelivery.Async then
      CheckEquals(1, lHits)
    else
      Check(lHits < aPosts, 'The backlog of a released bus must not run');
  finally
    lGate.Free;
  end;
end;

procedure TTestAsyncLane.BusReleaseStopsParallelLanes;
var
  i, lHits, lReleased: Integer;
  lBus: ImaxBus;
  lGate: TTestGate;
  lSubs: array[1..2] of ImaxSubscription;
begin
  lHits := 0;
  lReleased := 0;
  lGate := TTestGate.Create;
  try
    lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
    lSubs[1] := maxBusObj(lBus).Subscribe<IInterface>(
      procedure(const aValue: IInterface)
      begin
        TInterlocked.Increment(lHits);
        lGate.Release.WaitFor(cWaitMs);
      end, TmaxDelivery.Async);
    lSubs[2] := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        TInterlocked.Increment(lHits);
        lGate.Release.WaitFor(cWaitMs);
      end, TmaxDelivery.Async);
    try
      for i := 1 to 2000 do
        PostPayload(lBus, lReleased);
      PostRange(lBus, 1, 2000);
      Check(CountReached(lHits, 2), 'Both topics must be running');
      lBus := nil;
    finally
      lGate.Release.SetEvent;
    end;
    Check(CountReached(lReleased, 2000));
    Check(lSubs[1].WaitAndUnsubscribe(cWaitMs));
    Check(lSubs[2].WaitAndUnsubscribe(cWaitMs));
    CheckEquals(2, lHits, 'One running topic must not keep the backlog of another alive');
  finally
    lGate.Free;
  end;
end;

procedure TTestAsyncLane.ReleasedBusRejectsAQueuedLane;
const
  cRounds = 3000;
var
  i, lEntered, lFinished, lLate: Integer;
  lBus: ImaxBus;
  lQueued: array[1..2] of TmaxProc;
  lSubs: array[1..2] of ImaxSubscription;

  procedure QueueBothLanes;
  var
    lHeld: THeldScheduler;
  begin
    lHeld := THeldScheduler.Create;
    lBus := TmaxBus.Create(lHeld);
    lSubs[1] := maxBusObj(lBus).Subscribe<Integer>(SlowHandler(lEntered, lFinished), TmaxDelivery.Async);
    lSubs[2] := maxBusObj(lBus).Subscribe<IInterface>(CountingHandler(lLate), TmaxDelivery.Async);
    PostRange(lBus, 1, 1);
    maxBusObj(lBus).Post<IInterface>(nil);
    lQueued[1] := lHeld.Queue.Dequeue();
    lQueued[2] := lHeld.Queue.Dequeue();
  end;

begin
  lLate := 0;
  for i := 1 to cRounds do
  begin
    lEntered := 0;
    lFinished := 0;
    QueueBothLanes;
    FinishWorkers(StartWorkers(3,
      procedure(aWorker: Integer)
      begin
        case aWorker of
          0:
            lQueued[1]();
          1:
            begin
              // The first lane now holds the last reference. Start the second one while the first leaves.
              SpinUntil(lFinished, 1);
              lQueued[2]();
            end;
        else
          SpinUntil(lEntered, 1);
          lBus := nil;
          TInterlocked.Increment(lEntered);
        end;
      end));
  end;
  CheckEquals(0, lLate, 'A released bus delivered queued work');
end;

procedure TTestAsyncLane.SchedulerSwapMovesTheBacklog;
begin
  SchedulerSwapMoves(TmaxDelivery.Async);
end;

procedure TTestAsyncLane.SchedulerSwapMovesAParallelBacklog;
begin
  SchedulerSwapMoves(TmaxDelivery.Parallel);
end;

procedure TTestAsyncLane.SchedulerSwapMoves(aMode: TmaxDelivery);
var
  lBus: ImaxBus;
  lNew, lOld: THeldScheduler;
  lOrder: Integer;
  lKeepOld, lPrevious: IEventNexusScheduler;
  lSub: ImaxSubscription;
begin
  lOrder := 0;
  lBus := maxBus;
  lBus.Clear;
  lPrevious := maxGetAsyncScheduler;
  lOld := THeldScheduler.Create;
  lNew := THeldScheduler.Create;
  // The test still inspects the replaced scheduler.
  lKeepOld := lOld;
  maxSetAsyncScheduler(lOld);
  try
    lSub := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        lOrder := lOrder * 10 + aValue;
      end, aMode);
    PostRange(lBus, 1, 3);
    maxSetAsyncScheduler(lNew);
    lOld.Step;
    CheckEquals(1, lOrder, 'The replaced scheduler must stop after its current handler');
    CheckEquals(0, lOld.Queue.Count);
    CheckEquals(1, lNew.Queue.Count);
    lNew.Drain;
    CheckEquals(123, lOrder);
    lSub.Unsubscribe;
  finally
    maxSetAsyncScheduler(lPrevious);
  end;
  lKeepOld := nil;
end;

procedure TTestAsyncLane.UnsubscribeSkipsTheBacklog;
var
  lBus: ImaxBus;
  lFirst, lSecond: ImaxSubscription;
  lHeld: THeldScheduler;
  lOrder: string;
begin
  lOrder := '';
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lFirst := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      lOrder := lOrder + 'a' + IntToStr(aValue);
      if aValue = 1 then
        lSecond.Unsubscribe;
    end, TmaxDelivery.Async);
  lSecond := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      lOrder := lOrder + 'b' + IntToStr(aValue);
    end, TmaxDelivery.Async);
  PostRange(lBus, 1, 3);
  lHeld.Drain;
  CheckEquals('a1a2a3', lOrder);
  lFirst.Unsubscribe;
  lFirst := nil;
  lSecond := nil;
end;

procedure TTestAsyncLane.HandlerFailureKeepsTheLaneRunning;
begin
  HandlerFailureKeepsRunning(TmaxDelivery.Async);
end;

procedure TTestAsyncLane.HandlerFailureKeepsAParallelLaneRunning;
begin
  HandlerFailureKeepsRunning(TmaxDelivery.Parallel);
end;

procedure TTestAsyncLane.HandlerFailureKeepsRunning(aMode: TmaxDelivery);
var
  lBus: ImaxBus;
  lErrors, lHits: Integer;
  lHeld: THeldScheduler;
  lSub: ImaxSubscription;
begin
  lErrors := 0;
  lHits := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      if aValue = 2 then
        raise EConvertError.Create('expected');
      Inc(lHits);
    end, aMode);
  maxSetAsyncErrorHandler(
    procedure(const aTopic: string; const aError: Exception)
    begin
      if aError is EConvertError then
        Inc(lErrors);
    end);
  try
    PostRange(lBus, 1, 3);
    lHeld.Drain;
  finally
    maxSetAsyncErrorHandler(nil);
  end;
  CheckEquals(2, lHits);
  CheckEquals(1, lErrors);
  CheckEquals(UInt64(2), maxBusObj(lBus).GetStatsFor<Integer>.DeliveredTotal);
  CheckEquals(UInt64(1), maxBusObj(lBus).GetStatsFor<Integer>.ExceptionsTotal);
  Check(lSub.IsActive);
end;

procedure TTestAsyncLane.ClearedStatsStartFromZero;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lStats: TmaxTopicStats;
  lSub: ImaxSubscription;
begin
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      if aValue = 2 then
        lBus.Clear;
    end, TmaxDelivery.Async);
  try
    PostRange(lBus, 1, 3);
    lHeld.Drain;
    lStats := maxBusObj(lBus).GetStatsFor<Integer>;
    CheckEquals(UInt64(0), lStats.PostsTotal);
    CheckEquals(UInt64(0), lStats.DeliveredTotal, 'A cleared lane must not update the new counters');
  finally
    lSub := nil;
  end;
end;

procedure TTestAsyncLane.SlowSubscriberDelaysNobodyElse;
const
  cPosts = 1000;
var
  i, lBad: Integer;
  lBus: ImaxBus;
  lGate: TTestGate;
  lHits: array[0..2] of Integer;
  lSubs: array[0..2] of ImaxSubscription;
begin
  FillChar(lHits, SizeOf(lHits), 0);
  lBad := 0;
  lGate := TTestGate.Create;
  try
    lBus := TmaxBus.Create(CreateTTaskScheduler);
    for i := 0 to High(lSubs) do
      lSubs[i] := maxBusObj(lBus).Subscribe<Integer>(IndexedHandler(i,
        procedure(aIndex, aValue: Integer)
        begin
          if aIndex = 1 then
            lGate.Release.WaitFor(cWaitMs);
          if aValue <> lHits[aIndex] then
            TInterlocked.Increment(lBad);
          TInterlocked.Increment(lHits[aIndex]);
        end), TmaxDelivery.Async);
    try
      PostRange(lBus, 0, cPosts - 1);
      Check(CountReached(lHits[0], cPosts), 'The first subscriber had to wait');
      Check(CountReached(lHits[2], cPosts), 'The last subscriber had to wait');
      CheckEquals(0, lHits[1]);
    finally
      lGate.Release.SetEvent;
    end;
    Check(CountReached(lHits[1], cPosts));
    CheckEquals(0, lBad, 'A subscriber got its events out of order');
    for i := 0 to High(lSubs) do
      Check(lSubs[i].WaitAndUnsubscribe(cWaitMs));
  finally
    lGate.Free;
  end;
end;

procedure TTestAsyncLane.ManySubscribersShareAFewWorkers;
const
  cSubscribers = 300;
var
  i, lHits, lInside, lLimit: Integer;
  lBus: ImaxBus;
  lGate: TTestGate;
  lSubs: TArray<ImaxSubscription>;
begin
  lHits := 0;
  lInside := 0;
  lLimit := TThread.ProcessorCount;
  if lLimit < 8 then
    lLimit := 8;
  lGate := TTestGate.Create;
  try
    lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
    SetLength(lSubs, cSubscribers);
    for i := 0 to High(lSubs) do
      lSubs[i] := maxBusObj(lBus).Subscribe<Integer>(
        procedure(const aValue: Integer)
        begin
          TInterlocked.Increment(lInside);
          lGate.Release.WaitFor(cWaitMs);
          TInterlocked.Increment(lHits);
        end, TmaxDelivery.Async);
    try
      PostRange(lBus, 1, 1);
      Check(CountReached(lInside, lLimit), 'The topic must use all of its workers');
      TThread.Sleep(20);
      CheckEquals(lLimit, lInside, 'One topic must not start a worker for every subscriber');
    finally
      lGate.Release.SetEvent;
    end;
    Check(CountReached(lHits, cSubscribers));
  finally
    lGate.Free;
  end;
end;

procedure TTestAsyncLane.ParallelHandlersOverlap;
const
  cPosts = 6;
var
  lBus: ImaxBus;
  lGate: TTestGate;
  lInside: Integer;
  lSub: ImaxSubscription;
begin
  lInside := 0;
  lGate := TTestGate.Create;
  try
    lBus := TmaxBus.Create(CreateTTaskScheduler);
    lSub := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        TInterlocked.Increment(lInside);
        lGate.Release.WaitFor(cWaitMs);
      end, TmaxDelivery.Parallel);
    try
      PostRange(lBus, 1, cPosts);
      Check(CountReached(lInside, cPosts), 'Parallel callbacks of one subscriber must overlap');
    finally
      lGate.Release.SetEvent;
    end;
    Check(lSub.WaitAndUnsubscribe(cWaitMs));
    CheckEquals(UInt64(cPosts), maxBusObj(lBus).GetStatsFor<Integer>.DeliveredTotal);
  finally
    lGate.Free;
  end;
end;

procedure TTestAsyncLane.ParallelLosesNothing(const aScheduler: IEventNexusScheduler);
const
  cPosts = 4000;
  cProducers = 4;
  cSubscribers = 3;
var
  i, lBad, lHits: Integer;
  lBus: ImaxBus;
  lSeen: TArray<TArray<Integer>>;
  lSubs: TArray<ImaxSubscription>;
begin
  lBad := 0;
  lHits := 0;
  lBus := TmaxBus.Create(aScheduler);
  SetLength(lSeen, cSubscribers, cPosts * cProducers);
  SetLength(lSubs, cSubscribers);
  for i := 0 to High(lSubs) do
    lSubs[i] := maxBusObj(lBus).Subscribe<Integer>(IndexedHandler(i,
      procedure(aIndex, aValue: Integer)
      begin
        if TInterlocked.Increment(lSeen[aIndex][aValue]) <> 1 then
          TInterlocked.Increment(lBad);
        TInterlocked.Increment(lHits);
      end), TmaxDelivery.Parallel);
  FinishWorkers(StartWorkers(cProducers,
    procedure(aProducer: Integer)
    begin
      PostRange(lBus, aProducer * cPosts, (aProducer + 1) * cPosts - 1);
    end));
  Check(CountReached(lHits, cPosts * cProducers * cSubscribers), 'Deliveries were lost or duplicated');
  for i := 0 to High(lSubs) do
    Check(lSubs[i].WaitAndUnsubscribe(cWaitMs));
  CheckEquals(0, lBad, 'A value arrived twice');
end;

procedure TTestAsyncLane.ParallelLosesNothingOnTTask;
begin
  ParallelLosesNothing(CreateTTaskScheduler);
end;

procedure TTestAsyncLane.ParallelLosesNothingOnMaxAsync;
begin
  ParallelLosesNothing(CreateMaxAsyncScheduler);
end;

procedure TTestAsyncLane.ParallelLosesNothingOnRawThread;
begin
  ParallelLosesNothing(TmaxRawThreadScheduler.Create);
end;

procedure TTestAsyncLane.ParallelUnsubscribeWaitsForEveryHandler;
const
  cPosts = 50;
  cRunning = 4;
var
  lBus: ImaxBus;
  lEntered, lLeft: Integer;
  lGate: TTestGate;
  lSub: ImaxSubscription;
begin
  lEntered := 0;
  lLeft := 0;
  lGate := TTestGate.Create;
  try
    lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
    lSub := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        TInterlocked.Increment(lEntered);
        lGate.Release.WaitFor(cWaitMs);
        TInterlocked.Increment(lLeft);
      end, TmaxDelivery.Parallel);
    try
      PostRange(lBus, 1, cPosts);
      SpinUntil(lEntered, cRunning);
      Check(not lSub.WaitAndUnsubscribe(20), 'Running handlers must keep the wait open');
    finally
      lGate.Release.SetEvent;
    end;
    Check(lSub.WaitAndUnsubscribe(cWaitMs));
    CheckEquals(lEntered, lLeft, 'A handler was still running after the wait');
    Check(lEntered < cPosts, 'Waiting values must not reach a removed subscriber');
  finally
    lGate.Free;
  end;
end;

procedure TTestAsyncLane.ClearReleasesWaitingParallelPayloads;
const
  cPosts = 200;
var
  i, lEntered, lReleased: Integer;
  lBus: ImaxBus;
  lFresh, lSub: ImaxSubscription;
  lGate: TTestGate;
begin
  lEntered := 0;
  lReleased := 0;
  lGate := TTestGate.Create;
  try
    lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
    lSub := maxBusObj(lBus).Subscribe<IInterface>(
      procedure(const aValue: IInterface)
      begin
        TInterlocked.Increment(lEntered);
        lGate.Release.WaitFor(cWaitMs);
      end, TmaxDelivery.Parallel);
    try
      for i := 1 to cPosts do
        PostPayload(lBus, lReleased);
      SpinUntil(lEntered, 4);
      lBus.Clear;
      Check(lReleased > 0, 'Clear must release the waiting payloads');
      lFresh := maxBusObj(lBus).Subscribe<IInterface>(
        procedure(const aValue: IInterface)
        begin
          lGate.Done.SetEvent;
        end, TmaxDelivery.Parallel);
      PostPayload(lBus, lReleased);
      Check(lGate.Done.WaitFor(cWaitMs) = wrSignaled, 'A cleared handler must not delay new subscribers');
      Check(lFresh.WaitAndUnsubscribe(cWaitMs));
    finally
      lGate.Release.SetEvent;
    end;
    Check(CountReached(lReleased, cPosts + 1));
    Check(lSub.WaitAndUnsubscribe(cWaitMs));
    Check(lEntered < cPosts, 'Clear must cancel the waiting callbacks');
    CheckEquals(UInt64(1), maxBusObj(lBus).GetStatsFor<IInterface>.DeliveredTotal);
  finally
    lGate.Free;
  end;
end;

procedure TTestAsyncLane.ReplayComesFirst(const aScheduler: IEventNexusScheduler);
const
  cPosts = 5;
  cRounds = 200;
var
  i, lBad, lHits, lInside: Integer;
  lBus: ImaxBus;
  lSub: ImaxSubscription;
begin
  lBad := 0;
  lBus := TmaxBus.Create(aScheduler);
  maxBusObj(lBus).EnableSticky<Integer>(True);
  for i := 1 to cRounds do
  begin
    lHits := 0;
    lInside := 0;
    PostRange(lBus, 0, 0);
    lSub := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        if TInterlocked.Increment(lInside) <> 1 then
          TInterlocked.Increment(lBad);
        if aValue <> lHits then
          TInterlocked.Increment(lBad);
        TThread.SpinWait(50);
        TInterlocked.Decrement(lInside);
        TInterlocked.Increment(lHits);
      end, TmaxDelivery.Async);
    PostRange(lBus, 1, cPosts);
    Check(CountReached(lHits, cPosts + 1));
    Check(lSub.WaitAndUnsubscribe(cWaitMs));
  end;
  CheckEquals(0, lBad, 'The retained value must come before later posts');
end;

procedure TTestAsyncLane.ReplayComesFirstOnTTask;
begin
  ReplayComesFirst(CreateTTaskScheduler);
end;

procedure TTestAsyncLane.ReplayComesFirstOnMaxAsync;
begin
  ReplayComesFirst(CreateMaxAsyncScheduler);
end;

procedure TTestAsyncLane.SlowMainNeverDelaysAsync;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lOrder: string;
  lSubs: array[0..1] of ImaxSubscription;
begin
  lOrder := '';
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lSubs[0] := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      lOrder := lOrder + 'b' + IntToStr(aValue);
    end, TmaxDelivery.Background);
  lSubs[1] := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      lOrder := lOrder + 'a' + IntToStr(aValue);
    end, TmaxDelivery.Async);
  PostRange(lBus, 1, 2);
  // The Async worker comes first and finds both events.
  lHeld.Step;
  CheckEquals('a1a2', lOrder);
  lHeld.Drain;
  CheckEquals('a1a2b1b2', lOrder);
end;

procedure TTestAsyncLane.ClearReleasesTheLaneOfARemovedSubscriber;
var
  i, lReleased: Integer;
  lBus: ImaxBus;
  lGate: TTestGate;
  lSub: ImaxSubscription;
begin
  lReleased := 0;
  lGate := TTestGate.Create;
  try
    lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
    lSub := maxBusObj(lBus).Subscribe<IInterface>(
      procedure(const aValue: IInterface)
      begin
        lGate.Started.SetEvent;
        lGate.Release.WaitFor(cWaitMs);
      end, TmaxDelivery.Async);
    try
      for i := 1 to 100 do
        PostPayload(lBus, lReleased);
      Check(lGate.Started.WaitFor(cWaitMs) = wrSignaled);
      lSub.Unsubscribe;
      lBus.Clear;
      CheckEquals(99, lReleased, 'Clear must find the running lane of a removed subscriber');
    finally
      lGate.Release.SetEvent;
    end;
    Check(CountReached(lReleased, 100));
    Check(lSub.WaitAndUnsubscribe(cWaitMs));
  finally
    lGate.Free;
  end;
end;

procedure TTestAsyncLane.RefusalAfterAHandlerErrorSkipsTheLanes;
var
  lBus: ImaxBus;
  lErrors, lHits: Integer;
  lHeld: THeldScheduler;
  lSubs: array[1..3] of ImaxSubscription;
begin
  lErrors := 0;
  lHits := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lSubs[1] := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      raise EConvertError.Create('expected');
    end);
  lSubs[2] := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      Inc(lHits);
    end, TmaxDelivery.Main);
  lSubs[3] := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      Inc(lHits);
    end, TmaxDelivery.Async);
  maxSetMainThreadPolicy(Strict);
  try
    RunTestWorker(
      procedure
      begin
        lErrors := CountPostErrors(lBus);
      end);
    lHeld.Drain;
  finally
    maxSetMainThreadPolicy(DegradeToPosting);
  end;
  CheckEquals(2, lErrors, 'The poster needs the handler error and the refusal');
  CheckEquals(0, lHits, 'A refused post must not reach the Async subscriber');
end;

procedure TTestAsyncLane.QueuedRefusalLeavesTheLanesAlone;
var
  lBus: ImaxBus;
  lErrors, lSum: Integer;
  lHeld: THeldScheduler;
  lSubs: array[1..3] of ImaxSubscription;
begin
  lErrors := 0;
  lSum := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lSubs[1] := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
    end, TmaxDelivery.Background);
  lSubs[2] := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
    end, TmaxDelivery.Main);
  lSubs[3] := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      lSum := lSum * 10 + aValue;
    end, TmaxDelivery.Async);
  maxSetMainThreadPolicy(Strict);
  try
    // The first batch waits for its Background handler, so nobody can refuse the second post yet.
    PostRange(lBus, 2, 2);
    RunTestWorker(
      procedure
      begin
        lErrors := CountPostErrors(lBus);
      end);
    lHeld.Drain;
  finally
    maxSetMainThreadPolicy(DegradeToPosting);
  end;
  CheckEquals(0, lErrors);
  CheckEquals(21, lSum, 'An accepted post must reach the Async subscriber');
end;

procedure TTestAsyncLane.PosterSeesOnlyItsOwnRejections;
var
  lAsyncErrors: Integer;
  lBus: ImaxBus;
  lFirst, lSecond: ImaxSubscription;
  lScheduler: TInlineScheduler;
begin
  lAsyncErrors := 0;
  lScheduler := TInlineScheduler.Create;
  lBus := TmaxBus.Create(lScheduler);
  lFirst := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
    end, TmaxDelivery.Async);
  lSecond := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
    end, TmaxDelivery.Async);
  maxSetAsyncErrorHandler(
    procedure(const aTopic: string; const aError: Exception)
    begin
      Inc(lAsyncErrors);
    end);
  try
    lScheduler.Failing := True;
    // Another post arrives while the scheduler refuses the first one.
    lScheduler.OnReject :=
      procedure
      begin
        lSecond.Unsubscribe;
        PostRange(lBus, 2, 2);
      end;
    CheckEquals(1, CountPostErrors(lBus), 'The poster must not get the errors of another post');
    CheckEquals(1, lAsyncErrors, 'The other post must report its lost callback');
  finally
    maxSetAsyncErrorHandler(nil);
  end;
  lFirst.Unsubscribe;
  lSecond := nil;
end;

procedure TTestAsyncLane.RejectedReplayIsNeverThePostersError;
var
  lBus: ImaxBus;
  lErrors: string;
  lFirst, lLate: ImaxSubscription;
  lScheduler: TInlineScheduler;
begin
  lErrors := '';
  lScheduler := TInlineScheduler.Create;
  lBus := TmaxBus.Create(lScheduler);
  maxBusObj(lBus).EnableSticky<Integer>(True);
  lFirst := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
    end, TmaxDelivery.Async);
  maxSetAsyncErrorHandler(
    procedure(const aTopic: string; const aError: Exception)
    begin
      lErrors := lErrors + aError.ClassName + '/';
    end);
  try
    lScheduler.Failing := True;
    lScheduler.OnReject :=
      procedure
      begin
        lLate := maxBusObj(lBus).Subscribe<Integer>(
          procedure(const aValue: Integer)
          begin
          end, TmaxDelivery.Async);
      end;
    CheckEquals(1, CountPostErrors(lBus));
    CheckEquals('EInvalidOpException/', lErrors, 'The hook must see the lost replay');
    CheckEquals(UInt64(1), maxBusObj(lBus).GetStatsFor<Integer>.ExceptionsTotal);
    Check(lLate.IsActive);
  finally
    maxSetAsyncErrorHandler(nil);
  end;
  lFirst.Unsubscribe;
  lLate := nil;
end;

procedure TTestAsyncLane.ReplayNeverRepeatsAnEvent;
const
  cRounds = 20000;
var
  i, lBad, lHits, lLast, lStop: Integer;
  lBus: ImaxBus;
  lSub: ImaxSubscription;
  lWorkers: TObjectList<TThread>;
begin
  lBad := 0;
  lStop := 0;
  lBus := TmaxBus.Create(TInlineScheduler.Create);
  maxBusObj(lBus).EnableSticky<Integer>(True);
  PostRange(lBus, 1, 1);
  lWorkers := StartWorkers(1,
    procedure(aWorker: Integer)
    var
      lValue: Integer;
    begin
      lValue := 1;
      while TInterlocked.CompareExchange(lStop, 0, 0) = 0 do
      begin
        Inc(lValue);
        PostRange(lBus, lValue, lValue);
      end;
    end);
  for i := 1 to cRounds do
  begin
    lHits := 0;
    lLast := 0;
    lSub := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        if (lLast <> 0) and (aValue <> lLast + 1) then
          Inc(lBad);
        lLast := aValue;
        TInterlocked.Increment(lHits);
      end, TmaxDelivery.Async);
    // A repeated event would follow the replay at once.
    SpinUntil(lHits, 3);
    if not lSub.WaitAndUnsubscribe(cWaitMs) then
      Inc(lBad);
  end;
  TInterlocked.Exchange(lStop, 1);
  FinishWorkers(lWorkers);
  CheckEquals(0, lBad, 'A new subscriber got one event twice or missed one');
end;

procedure TTestAsyncLane.SubscribingDestructorGetsTheEventOnce;
var
  lBus: ImaxBus;
  lHits: Integer;
  lSub: ImaxSubscription;
begin
  lHits := 0;
  lBus := TmaxBus.Create(TInlineScheduler.Create);
  maxBusObj(lBus).EnableSticky<IInterface>(True);
  // The bus drops this event while it retains the next one. That is the middle of a post.
  maxBusObj(lBus).Post<IInterface>(TLeavingEvent.Create(
    procedure
    begin
      lSub := maxBusObj(lBus).Subscribe<IInterface>(
        procedure(const aValue: IInterface)
        begin
          Inc(lHits);
        end, TmaxDelivery.Async);
    end));
  maxBusObj(lBus).Post<IInterface>(nil);
  Check(lSub <> nil);
  CheckEquals(1, lHits, 'The subscriber got the event as a replay and as a post');
  lSub.Unsubscribe;
  lSub := nil;
end;

type
  TReusedBlocks = array[0..15] of PByte;

const
  cPattern = $55;

// Takes over the memory of a freed lane, so a late write into it shows up.
procedure ReuseFreedLanes(out aBlocks: TReusedBlocks);
var
  i: Integer;
begin
  for i := 0 to High(aBlocks) do
  begin
    GetMem(aBlocks[i], TLaneQueue<Integer>.InstanceSize);
    FillChar(aBlocks[i]^, TLaneQueue<Integer>.InstanceSize, cPattern);
  end;
end;

function CountChangedBytes(const aBlocks: TReusedBlocks): Integer;
var
  i, j: Integer;
begin
  Result := 0;
  for i := 0 to High(aBlocks) do
  begin
    for j := 0 to TLaneQueue<Integer>.InstanceSize - 1 do
      if aBlocks[i][j] <> cPattern then
        Inc(Result);
    FreeMem(aBlocks[i]);
  end;
end;

procedure TTestAsyncLane.ReleasedBusForgetsAFreedLane;
var
  lBlocks: TReusedBlocks;
  lBus: ImaxBus;
  lGate: TTestGate;
  lHeld: THeldScheduler;
  lSubs: array[1..2] of ImaxSubscription;
  lTask: array[1..2] of TmaxProc;
  lWorkers: TObjectList<TThread>;
begin
  lGate := TTestGate.Create;
  try
    lHeld := THeldScheduler.Create;
    lBus := TmaxBus.Create(lHeld);
    lSubs[1] := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        lGate.Started.SetEvent;
        if lGate.Release.WaitFor(cWaitMs) = wrSignaled then
          lGate.Done.SetEvent;
      end, TmaxDelivery.Async);
    lSubs[2] := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
      end, TmaxDelivery.Async);
    PostRange(lBus, 1, 1);
    lTask[1] := lHeld.Queue.Dequeue();
    lWorkers := StartWorkers(1,
      procedure(aWorker: Integer)
      begin
        lTask[1]();
      end);
    try
      Check(lGate.Started.WaitFor(cWaitMs) = wrSignaled);
      lTask[2] := lHeld.Queue.Dequeue();
      // The crew now holds the only reference to the second lane.
      lSubs[2].Unsubscribe;
      lBus := nil;
      // This worker finds an abandoned bus and lets the lane go while the first one still runs.
      lTask[2]();
      ReuseFreedLanes(lBlocks);
    finally
      lGate.Release.SetEvent;
      FinishWorkers(lWorkers);
    end;
    Check(lGate.Done.WaitFor(0) = wrSignaled, 'The first worker left before the second lane was freed');
    CheckEquals(0, CountChangedBytes(lBlocks), 'A worker wrote into a freed lane');
  finally
    lGate.Free;
  end;
end;

function CountSignal(aHits: PInteger): TmaxProc;
begin
  Result :=
    procedure
    begin
      TInterlocked.Increment(aHits^);
    end;
end;

function CountValue(aHits: PInteger): TmaxProcOf<Integer>;
begin
  Result :=
    procedure(const aValue: Integer)
    begin
      TInterlocked.Increment(aHits^);
    end;
end;

procedure TTestAsyncLane.FirstStickyPostReachesAJoiningSubscriber;
const
  cRounds = 3000;
var
  i, lBad: Integer;
  lBus: ImaxBus;
  lHits: array[0..3] of TArray<Integer>;
  lMailbox: ImaxMailbox;
  lReady: TArray<Integer>;
  lSubs: TArray<ImaxSubscription>;
begin
  lBad := 0;
  for i := 0 to High(lHits) do
    SetLength(lHits[i], cRounds);
  SetLength(lReady, cRounds);
  SetLength(lSubs, 4 * cRounds);
  lMailbox := TmaxMailbox.Create;
  lBus := TmaxBus.Create(TInlineScheduler.Create);
  maxBusObj(lBus).EnableSticky<Integer>(True);
  for i := 0 to cRounds - 1 do
    maxBusObj(lBus).EnableStickyNamed('s' + IntToStr(i), True);
  // Each round uses new topics, so every post is the first one.
  FinishWorkers(StartWorkers(2,
    procedure(aWorker: Integer)
    var
      j: Integer;
      lName: string;
    begin
      for j := 0 to cRounds - 1 do
      begin
        lName := 's' + IntToStr(j);
        TInterlocked.Increment(lReady[j]);
        SpinUntil(lReady[j], 2);
        if aWorker = 0 then
        begin
          TThread.SpinWait(j mod 50);
          maxBusObj(lBus).TryPostNamedOf<Integer>(lName, 1);
          lBus.TryPostNamed(lName);
        end else begin
          lSubs[4 * j] := maxBusObj(lBus).SubscribeNamedOf<Integer>(lName, CountValue(@lHits[0][j]));
          lSubs[4 * j + 1] := lBus.SubscribeNamed(lName, CountSignal(@lHits[1][j]));
          lSubs[4 * j + 2] := maxBusObj(lBus).SubscribeNamedOfIn<Integer>(lName, lMailbox, CountValue(@lHits[2][j]));
          lSubs[4 * j + 3] := maxBusObj(lBus).SubscribeNamedIn(lName, lMailbox, CountSignal(@lHits[3][j]));
        end;
      end;
    end));
  lMailbox.PumpAll;
  for i := 0 to cRounds - 1 do
    if (lHits[0][i] <> 1) or (lHits[1][i] <> 1) or (lHits[2][i] <> 1) or (lHits[3][i] <> 1) then
      Inc(lBad);
  CheckEquals(0, lBad, 'A joining subscriber got the first event twice or not at all');
end;

// The bus holds the only reference when this returns.
procedure PostLeaving(const aBus: ImaxBus; const aAction: TProc);
begin
  maxBusObj(aBus).Post<IInterface>(TLeavingEvent.Create(aAction));
end;

procedure TTestAsyncLane.FailingReleaseKeepsTheLaneRunning;
begin
  FailingReleaseKeepsRunning(TmaxDelivery.Async);
end;

procedure TTestAsyncLane.FailingReleaseKeepsAParallelLaneRunning;
begin
  FailingReleaseKeepsRunning(TmaxDelivery.Parallel);
end;

procedure TTestAsyncLane.FailingReleaseKeepsRunning(aMode: TmaxDelivery);
var
  lBus: ImaxBus;
  lErrors, lHits: Integer;
  lHeld: THeldScheduler;
  lSub: ImaxSubscription;
begin
  lErrors := 0;
  lHits := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lSub := maxBusObj(lBus).Subscribe<IInterface>(CountingHandler(lHits), aMode);
  maxSetAsyncErrorHandler(
    procedure(const aTopic: string; const aError: Exception)
    begin
      if aError is EConvertError then
        Inc(lErrors);
    end);
  try
    PostLeaving(lBus,
      procedure
      begin
        raise EConvertError.Create('expected');
      end);
    maxBusObj(lBus).Post<IInterface>(nil);
    maxBusObj(lBus).Post<IInterface>(nil);
    lHeld.Drain;
    CheckEquals(3, lHits, 'The values behind a failing payload need a worker');
    CheckEquals(1, lErrors);
    maxBusObj(lBus).Post<IInterface>(nil);
    lHeld.Drain;
    CheckEquals(4, lHits);
  finally
    maxSetAsyncErrorHandler(nil);
  end;
  Check(lSub.IsActive);
end;

type
  // Counts the copies of a value that carries a number.
  TCopiedEvent = record
    Id: Integer;
    class var Copies: Integer;
    class operator Initialize(out aDest: TCopiedEvent);
    class operator Assign(var aDest: TCopiedEvent; const [ref] aSource: TCopiedEvent);
  end;

class operator TCopiedEvent.Initialize(out aDest: TCopiedEvent);
begin
  aDest.Id := 0;
end;

class operator TCopiedEvent.Assign(var aDest: TCopiedEvent; const [ref] aSource: TCopiedEvent);
begin
  aDest.Id := aSource.Id;
  if aSource.Id <> 0 then
    Inc(Copies);
end;

procedure TTestAsyncLane.WaitingValuesMoveWithoutACopy;
var
  i, lCopies, lSum: Integer;
  lBus: ImaxBus;
  lEvent: TCopiedEvent;
  lHeld: THeldScheduler;
  lSub: ImaxSubscription;
begin
  lSum := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lSub := maxBusObj(lBus).Subscribe<TCopiedEvent>(
    procedure(const aValue: TCopiedEvent)
    begin
      lSum := lSum * 10 + aValue.Id;
    end, TmaxDelivery.Parallel);
  for i := 1 to 3 do
  begin
    lEvent.Id := i;
    maxBusObj(lBus).Post<TCopiedEvent>(lEvent);
  end;
  lCopies := TCopiedEvent.Copies;
  lHeld.Drain;
  CheckEquals(123, lSum);
  // A copy runs payload code under the topic monitor. If it fails there, the worker cannot recover.
  CheckEquals(lCopies, TCopiedEvent.Copies, 'A worker must take a value without a copy');
  Check(lSub.IsActive);
end;

type
  // Owns a resource from its initialization on, like a record that creates a list for itself.
  TOwningEvent = record
    Id: Integer;
    Owns: Boolean;
    class var Live: Integer;
    class operator Initialize(out aDest: TOwningEvent);
    class operator Finalize(var aDest: TOwningEvent);
    class operator Assign(var aDest: TOwningEvent; const [ref] aSource: TOwningEvent);
  end;

class operator TOwningEvent.Initialize(out aDest: TOwningEvent);
begin
  aDest.Id := 0;
  aDest.Owns := True;
  TInterlocked.Increment(Live);
end;

class operator TOwningEvent.Finalize(var aDest: TOwningEvent);
begin
  if aDest.Owns then
    TInterlocked.Decrement(Live);
  aDest.Owns := False;
end;

class operator TOwningEvent.Assign(var aDest: TOwningEvent; const [ref] aSource: TOwningEvent);
begin
  aDest.Id := aSource.Id;
end;

function SumOwningEvents: Integer;
var
  i, lSum: Integer;
  lBus: ImaxBus;
  lEvent: TOwningEvent;
  lHeld: THeldScheduler;
  lSub: ImaxSubscription;
begin
  lSum := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lSub := maxBusObj(lBus).Subscribe<TOwningEvent>(
    procedure(const aValue: TOwningEvent)
    begin
      lSum := lSum * 10 + aValue.Id;
    end, TmaxDelivery.Parallel);
  for i := 1 to 3 do
  begin
    lEvent.Id := i;
    maxBusObj(lBus).Post<TOwningEvent>(lEvent);
  end;
  lHeld.Drain;
  lSub.Unsubscribe;
  Result := lSum;
end;

procedure TTestAsyncLane.WaitingValuesKeepTheirResources;
begin
  CheckEquals(123, SumOwningEvents);
  CheckEquals(0, TOwningEvent.Live, 'A worker lost the resource of a value');
end;

procedure TTestAsyncLane.RefusalAfterABackgroundErrorSkipsTheLanes;
var
  lBus: ImaxBus;
  lErrors: array[1..2] of Integer;
  lHits: Integer;
  lSubs: array[1..3] of ImaxSubscription;
begin
  lHits := 0;
  lBus := TmaxBus.Create(TInlineScheduler.Create);
  lSubs[1] := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      raise EConvertError.Create('expected');
    end, TmaxDelivery.Background);
  lSubs[2] := maxBusObj(lBus).Subscribe<Integer>(CountValue(@lHits), TmaxDelivery.Main);
  lSubs[3] := maxBusObj(lBus).Subscribe<Integer>(CountValue(@lHits), TmaxDelivery.Async);
  maxSetMainThreadPolicy(Strict);
  try
    RunTestWorker(
      procedure
      begin
        lErrors[1] := CountPostErrors(lBus);
        // The refused batch must not block the next one.
        lErrors[2] := CountPostErrors(lBus);
      end);
  finally
    maxSetMainThreadPolicy(DegradeToPosting);
  end;
  CheckEquals(2, lErrors[1], 'The poster needs the Background error and the refusal');
  CheckEquals(2, lErrors[2]);
  CheckEquals(0, lHits, 'A refused post must not reach the Async subscriber');
end;

procedure TTestAsyncLane.RejectionNamesThePlaceInThePost;
var
  lBus: ImaxBus;
  lFirst, lSecond: ImaxSubscription;
  lIndexes: string;
  lScheduler: TInlineScheduler;
begin
  lScheduler := TInlineScheduler.Create;
  lScheduler.Failing := True;
  lBus := TmaxBus.Create(lScheduler);
  lFirst := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      // The second subscriber moves up in the list, but not in the list of this post.
      lFirst.Unsubscribe;
      raise EConvertError.Create('expected');
    end);
  lSecond := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
    end, TmaxDelivery.Async);
  try
    PostRange(lBus, 1, 1);
  except
    on e: EmaxDispatchError do
      lIndexes := Format('%d/%d/%d', [Length(e.Details), e.Details[0].SubscriberIndex, e.Details[1].SubscriberIndex]);
  end;
  CheckEquals('2/0/1', lIndexes);
  Check(lSecond.IsActive);
end;

{ TTestTopicClaim }

procedure TTestTopicClaim.ContendedPostsNeverOverlap;
const
  cPosts = 50000;
  cProducers = 4;
  cStride = 1000000;
var
  i, lBad, lHits, lInside: Integer;
  lBus: ImaxBus;
  lLast: array[0..cProducers - 1] of Integer;
  lSub: ImaxSubscription;
begin
  lBad := 0;
  lHits := 0;
  lInside := 0;
  for i := 0 to cProducers - 1 do
    lLast[i] := -1;
  lBus := TmaxBus.Create(TInlineScheduler.Create);
  // The plain counter proves that one thread owns the topic at a time.
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      if TInterlocked.Increment(lInside) <> 1 then
        TInterlocked.Increment(lBad);
      if aValue mod cStride <> lLast[aValue div cStride] + 1 then
        TInterlocked.Increment(lBad);
      lLast[aValue div cStride] := aValue mod cStride;
      Inc(lHits);
      TInterlocked.Decrement(lInside);
    end);
  FinishWorkers(StartWorkers(cProducers,
    procedure(aProducer: Integer)
    begin
      PostRange(lBus, aProducer * cStride, aProducer * cStride + cPosts - 1);
    end));
  Check(lSub.WaitAndUnsubscribe(cWaitMs));
  CheckEquals(cPosts * cProducers, lHits);
  CheckEquals(0, lBad);
  CheckEquals(UInt64(cPosts * cProducers), maxBusObj(lBus).GetStatsFor<Integer>.DeliveredTotal);
end;

// A local factory gives each handler its own captured object.
function TrackedHandler(var aReleased: Integer; const aAction: TProc<Boolean>): TmaxProcOf<Integer>;
var
  lCaptured: IInterface;
  lReleased: PInteger;
begin
  lCaptured := TTrackedEvent.Create(aReleased);
  lReleased := @aReleased;
  Result :=
    procedure(const aValue: Integer)
    begin
      aAction(False);
      // The action removed this handler, but its captured state must stay valid until it returns.
      aAction((lCaptured <> nil) and (TInterlocked.CompareExchange(lReleased^, 0, 0) = 0));
    end;
end;

// The caller must not hold a temporary reference to the handler, so subscribe in a separate frame.
procedure SubscribeTracked(const aBus: ImaxBus; out aSub: ImaxSubscription; var aReleased: Integer;
  const aAction: TProc<Boolean>);
begin
  aSub := maxBusObj(aBus).Subscribe<Integer>(TrackedHandler(aReleased, aAction));
end;

procedure TTestTopicClaim.SelfRemovalKeepsTheRunningClosure;
var
  lBus: ImaxBus;
  lKept: Boolean;
  lReleased: Integer;
  lSub: ImaxSubscription;
begin
  lKept := False;
  lReleased := 0;
  lBus := TmaxBus.Create(TInlineScheduler.Create);
  SubscribeTracked(lBus, lSub, lReleased,
    procedure(aAlive: Boolean)
    begin
      if lSub <> nil then
        lSub.Unsubscribe;
      lSub := nil;
      lKept := aAlive;
    end);
  PostRange(lBus, 1, 1);
  Check(lKept, 'The running handler lost its captured state');
  CheckEquals(1, lReleased, 'The removed handler must be released after its last dispatch');
end;

procedure TTestTopicClaim.ClearDuringDispatchKeepsTheRunningClosure;
var
  lBus: ImaxBus;
  lFresh, lSub: ImaxSubscription;
  lHits, lReleased: Integer;
  lKept: Boolean;
begin
  lHits := 0;
  lKept := False;
  lReleased := 0;
  lBus := TmaxBus.Create(TInlineScheduler.Create);
  SubscribeTracked(lBus, lSub, lReleased,
    procedure(aAlive: Boolean)
    begin
      if lSub <> nil then
      begin
        lBus.Clear;
        lSub := nil;
        lFresh := maxBusObj(lBus).Subscribe<Integer>(
          procedure(const aValue: Integer)
          begin
            Inc(lHits, aValue);
          end);
        PostRange(lBus, 5, 5);
      end;
      lKept := aAlive;
    end);
  PostRange(lBus, 1, 1);
  Check(lKept, 'The running handler lost its captured state');
  CheckEquals(1, lReleased);
  PostRange(lBus, 7, 7);
  CheckEquals(12, lHits);
  lFresh := nil;
end;

procedure TTestTopicClaim.SubscriberChurnLosesNothing;
const
  cPosts = 50000;
  cProducers = 3;
var
  lBus: ImaxBus;
  lBusy, lHits, lReleased, lRounds: Integer;
  lKeep: ImaxSubscription;
  lWorkers: TObjectList<TThread>;

  procedure Cycle;
  var
    lSub: ImaxSubscription;
  begin
    SubscribeTracked(lBus, lSub, lReleased,
      procedure(aAlive: Boolean)
      begin
      end);
    lSub.Unsubscribe;
  end;

begin
  lBusy := cProducers;
  lHits := 0;
  lReleased := 0;
  lRounds := 0;
  lBus := TmaxBus.Create(TInlineScheduler.Create);
  lKeep := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      Inc(lHits);
    end);
  lWorkers := StartWorkers(cProducers,
    procedure(aProducer: Integer)
    begin
      try
        PostRange(lBus, 1, cPosts);
      finally
        TInterlocked.Decrement(lBusy);
      end;
    end);
  try
    while (TInterlocked.CompareExchange(lBusy, 0, 0) <> 0) or (lRounds = 0) do
    begin
      Cycle;
      Inc(lRounds);
    end;
  finally
    FinishWorkers(lWorkers);
  end;
  Check(lKeep.WaitAndUnsubscribe(cWaitMs));
  CheckEquals(cPosts * cProducers, lHits, 'Subscriber changes must not lose posts for others');
  CheckEquals(lRounds, lReleased, 'Every removed handler must be released');
end;

procedure TTestTopicClaim.NewAsyncSubscriberNeverRunsInline;
const
  cRounds = 20000;
var
  i, lBusy, lInline: Integer;
  lBus: ImaxBus;
  lKeep: ImaxSubscription;
  lWorkers: TObjectList<TThread>;
begin
  lBusy := 1;
  lInline := 0;
  // This scheduler never runs its work, so every call below came straight from a post.
  lBus := TmaxBus.Create(TDiscardingScheduler.Create);
  lKeep := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
    end);
  lWorkers := StartWorkers(2,
    procedure(aProducer: Integer)
    begin
      while TInterlocked.CompareExchange(lBusy, 0, 0) <> 0 do
        PostRange(lBus, 1, 100);
    end);
  try
    for i := 1 to cRounds do
      maxBusObj(lBus).Subscribe<Integer>(
        procedure(const aValue: Integer)
        begin
          TInterlocked.Increment(lInline);
        end, TmaxDelivery.Async).Unsubscribe;
  finally
    TInterlocked.Exchange(lBusy, 0);
    FinishWorkers(lWorkers);
  end;
  CheckEquals(0, lInline, 'An async handler ran on the posting thread');
  lKeep.Unsubscribe;
end;

// A handler records the first event it saw.
function FirstEventHandler(var aFirst: Integer): TmaxProcOf<Integer>;
var
  lFirst: PInteger;
begin
  lFirst := @aFirst;
  Result :=
    procedure(const aValue: Integer)
    begin
      TInterlocked.CompareExchange(lFirst^, aValue, 0);
    end;
end;

procedure TTestTopicClaim.EarlierAsyncSubscriberMissesNothing;
const
  cRounds = 20000;
var
  i, lBad, lBusy: Integer;
  lBus: ImaxBus;
  lFirst: array[1..2] of Integer;
  lKeep: ImaxSubscription;
  lSubs: array[1..2] of ImaxSubscription;
  lWorkers: TObjectList<TThread>;
begin
  lBad := 0;
  lBusy := 1;
  lBus := TmaxBus.Create(TInlineScheduler.Create);
  lKeep := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
    end);
  lWorkers := StartWorkers(1,
    procedure(aProducer: Integer)
    var
      lId: Integer;
    begin
      lId := 0;
      while TInterlocked.CompareExchange(lBusy, 0, 0) <> 0 do
      begin
        Inc(lId);
        PostRange(lBus, lId, lId);
      end;
    end);
  try
    for i := 1 to cRounds do
    begin
      lFirst[1] := 0;
      lFirst[2] := 0;
      lSubs[1] := maxBusObj(lBus).Subscribe<Integer>(FirstEventHandler(lFirst[1]), TmaxDelivery.Async);
      lSubs[2] := maxBusObj(lBus).Subscribe<Integer>(FirstEventHandler(lFirst[2]));
      SpinUntil(lFirst[1], 1);
      SpinUntil(lFirst[2], 1);
      if lFirst[1] > lFirst[2] then
        Inc(lBad);
      lSubs[1].WaitAndUnsubscribe(cWaitMs);
      lSubs[2].WaitAndUnsubscribe(cWaitMs);
    end;
  finally
    TInterlocked.Exchange(lBusy, 0);
    FinishWorkers(lWorkers);
  end;
  CheckEquals(0, lBad, 'A later subscriber got an event that an earlier one missed');
  lKeep.Unsubscribe;
end;

// Every subscription counts its own callers.
function ExclusiveHandler(var aBad, aHits: Integer): TmaxProcOf<Integer>;
var
  lBad, lHits: PInteger;
  lInside: Integer;
begin
  lBad := @aBad;
  lHits := @aHits;
  lInside := 0;
  Result :=
    procedure(const aValue: Integer)
    begin
      if TInterlocked.Increment(lInside) <> 1 then
        TInterlocked.Increment(lBad^);
      TThread.SpinWait(20);
      TInterlocked.Increment(lHits^);
      TInterlocked.Decrement(lInside);
    end;
end;

function SubscribeExclusive(const aBus: ImaxBus; aCount: Integer; var aBad, aHits: Integer): TArray<ImaxSubscription>;
var
  i: Integer;
begin
  SetLength(Result, aCount);
  for i := 0 to High(Result) do
    Result[i] := maxBusObj(aBus).Subscribe<Integer>(ExclusiveHandler(aBad, aHits));
end;

procedure TTestTopicClaim.EmptyTopicAcceptsDuringSubscribe;
const
  cRounds = 30000;
var
  i, lPosted, lRejected, lRound: Integer;
  lBus: ImaxBus;
  lSub: ImaxSubscription;
  lWorkers: TObjectList<TThread>;
begin
  lPosted := 0;
  lRejected := 0;
  lRound := 0;
  lBus := TmaxBus.Create(TInlineScheduler.Create);
  // Leave an existing topic without subscribers.
  maxBusObj(lBus).Subscribe<Integer>(IndexedHandler(0, nil)).Unsubscribe;
  lWorkers := StartWorkers(1,
    procedure(aProducer: Integer)
    var
      j: Integer;
    begin
      for j := 1 to cRounds do
      begin
        SpinUntil(lRound, j);
        if not maxBusObj(lBus).TryPost<Integer>(j) then
          TInterlocked.Increment(lRejected);
        TInterlocked.Increment(lPosted);
      end;
    end);
  try
    for i := 1 to cRounds do
    begin
      TInterlocked.Increment(lRound);
      lSub := maxBusObj(lBus).Subscribe<Integer>(
        procedure(const aValue: Integer)
        begin
        end, TmaxDelivery.Async);
      SpinUntil(lPosted, i);
      lSub.Unsubscribe;
    end;
  finally
    FinishWorkers(lWorkers);
  end;
  CheckEquals(0, lRejected, 'A post saw neither an empty topic nor its new subscriber');
end;

procedure CheckCleared(const aName: string; const aStats: TmaxTopicStats);
begin
  Assert.AreEqual<UInt64>(0, aStats.PostsTotal, aName + ' posts');
  Assert.AreEqual<UInt64>(0, aStats.DeliveredTotal, aName + ' deliveries');
  Assert.AreEqual<UInt64>(0, aStats.ExceptionsTotal, aName + ' exceptions');
end;

procedure TTestTopicClaim.ClearInAHandlerLeavesNoCounts;
const
  cTopic = 'claim.clear';
var
  lBus: ImaxBus;
  lClear: TmaxProc;
  lFail, lMixed: Boolean;
  lMailbox: ImaxMailbox;
  lSubs: array[0..1] of ImaxSubscription;

  procedure RunOnce(const aAction: TProc);
  begin
    try
      aAction();
      Check(not lFail, 'The handler error must surface');
    except
      on e: Exception do
        Check(lFail, e.Message);
    end;
  end;

begin
  lBus := TmaxBus.Create(TInlineScheduler.Create);
  lMailbox := TmaxMailbox.Create;
  lClear :=
    procedure
    begin
      lBus.Clear;
      if lFail then
        raise EInvalidOpException.Create('after Clear');
    end;
  for lFail in [False, True] do
  begin
    for lMixed in [False, True] do
    begin
      lSubs[0] := maxBusObj(lBus).Subscribe<Integer>(
        procedure(const aValue: Integer)
        begin
          lClear();
        end);
      // A second delivery mode takes the general path.
      if lMixed then
        lSubs[1] := maxBusObj(lBus).Subscribe<Integer>(IndexedHandler(0, nil), TmaxDelivery.Main);
      RunOnce(
        procedure
        begin
          PostRange(lBus, 1, 1);
        end);
      CheckCleared('typed', maxBusObj(lBus).GetStatsFor<Integer>);
    end;
    lSubs[0] := lBus.SubscribeNamed(cTopic, lClear);
    RunOnce(
      procedure
      begin
        lBus.PostNamed(cTopic);
      end);
    CheckCleared('named', maxBusObj(lBus).GetStatsNamed(cTopic));
    lSubs[0] := maxBusObj(lBus).SubscribeIn<Integer>(lMailbox,
      procedure(const aValue: Integer)
      begin
        lClear();
      end);
    PostRange(lBus, 1, 1);
    RunOnce(
      procedure
      begin
        lMailbox.PumpAll;
      end);
    CheckCleared('mailbox', maxBusObj(lBus).GetStatsFor<Integer>);
  end;
  lMailbox.Close;
end;

procedure TTestTopicClaim.ClearNeverReentersAHandler;
const
  cRounds = 20000;
  cSubscribers = 16;
var
  i, lBad, lBusy, lHits: Integer;
  lBus: ImaxBus;
  lSubs: TArray<ImaxSubscription>;
  lWorkers: TObjectList<TThread>;
begin
  lBad := 0;
  lBusy := 1;
  lHits := 0;
  lBus := TmaxBus.Create(TInlineScheduler.Create);
  lWorkers := StartWorkers(3,
    procedure(aProducer: Integer)
    begin
      while TInterlocked.CompareExchange(lBusy, 0, 0) <> 0 do
        PostRange(lBus, 1, 100);
    end);
  try
    for i := 1 to cRounds do
    begin
      TInterlocked.Exchange(lHits, 0);
      lSubs := SubscribeExclusive(lBus, cSubscribers, lBad, lHits);
      SpinUntil(lHits, 1);
      lBus.Clear;
    end;
  finally
    TInterlocked.Exchange(lBusy, 0);
    FinishWorkers(lWorkers);
  end;
  CheckEquals(0, lBad, 'Clear let a second thread into a running handler');
end;

procedure TTestTopicClaim.FailingStickyReleaseKeepsTheTopicOpen;
var
  lBus: ImaxBus;
  lFailed: Boolean;
  lHits: Integer;
  lSub: ImaxSubscription;
begin
  lHits := 0;
  lFailed := False;
  lBus := TmaxBus.Create(TInlineScheduler.Create);
  maxBusObj(lBus).EnableSticky<IInterface>(True);
  lSub := maxBusObj(lBus).Subscribe<IInterface>(CountingHandler(lHits));
  PostLeaving(lBus,
    procedure
    begin
      raise EConvertError.Create('expected');
    end);
  CheckEquals(1, lHits);
  try
    // This post replaces the retained event, whose destructor fails.
    maxBusObj(lBus).Post<IInterface>(nil);
  except
    on EConvertError do
      lFailed := True;
  end;
  Check(lFailed, 'The poster must see the failure');
  lHits := 0;
  maxBusObj(lBus).Post<IInterface>(nil);
  CheckEquals(1, lHits, 'The failed release left the topic claimed');
  Check(lSub.IsActive);
end;

procedure TTestTopicClaim.FailingQueuedReleaseKeepsTheTopicOpen;
var
  lBus: ImaxBus;
  lFailed: Boolean;
  lHits: Integer;
  lSub: ImaxSubscription;
begin
  lHits := 0;
  lFailed := False;
  lBus := TmaxBus.Create(TInlineScheduler.Create);
  lSub := maxBusObj(lBus).Subscribe<IInterface>(
    procedure(const aValue: IInterface)
    begin
      Inc(lHits);
      if lHits = 1 then
        // This event waits in the topic queue, which holds its last reference.
        PostLeaving(lBus,
          procedure
          begin
            raise EConvertError.Create('expected');
          end);
    end);
  try
    maxBusObj(lBus).Post<IInterface>(nil);
  except
    on EConvertError do
      lFailed := True;
  end;
  Check(lFailed, 'The poster must see the failure');
  CheckEquals(2, lHits);
  maxBusObj(lBus).Post<IInterface>(nil);
  CheckEquals(3, lHits, 'The failed release left the topic claimed');
  Check(lSub.IsActive);
end;

procedure TTestTopicClaim.ClearChurnReleasesEverything;
const
  cPosts = 20000;
  cProducers = 3;
var
  lBus: ImaxBus;
  lBusy, lCreated, lHits, lReleased, lStart: Integer;
  lSubs: array[1..2] of ImaxSubscription;
  lWorkers: TObjectList<TThread>;

  procedure Resubscribe;
  begin
    lSubs[1] := maxBusObj(lBus).Subscribe<IInterface>(CountingHandler(lHits));
    lSubs[2] := maxBusObj(lBus).Subscribe<IInterface>(CountingHandler(lHits), TmaxDelivery.Async);
  end;

begin
  lBusy := cProducers;
  lCreated := cPosts * cProducers;
  lHits := 0;
  lReleased := 0;
  lBus := TmaxBus.Create(CreateTTaskScheduler);
  Resubscribe;
  lWorkers := StartWorkers(cProducers,
    procedure(aProducer: Integer)
    var
      i: Integer;
    begin
      try
        for i := 1 to cPosts do
          PostPayload(lBus, lReleased);
      finally
        TInterlocked.Decrement(lBusy);
      end;
    end);
  try
    while TInterlocked.CompareExchange(lBusy, 0, 0) <> 0 do
    begin
      lStart := TInterlocked.CompareExchange(lHits, 0, 0);
      while (TInterlocked.CompareExchange(lHits, 0, 0) = lStart) and (TInterlocked.CompareExchange(lBusy, 0, 0) <> 0) do
        TThread.SpinWait(5);
      lBus.Clear;
      Resubscribe;
    end;
  finally
    FinishWorkers(lWorkers);
  end;
  lBus.Clear;
  Check(CountReached(lReleased, lCreated), 'Payloads leaked or were released twice');
  Check(lHits > 0, 'The churn never delivered anything');
  Resubscribe;
  Check(lSubs[1].WaitAndUnsubscribe(cWaitMs));
  lHits := 0;
  PostPayload(lBus, lReleased);
  Check(CountReached(lHits, 1), 'The topic must still work after repeated resets');
  Check(CountReached(lReleased, lCreated + 1));
end;

{ TTestAttributedLane }

type
  TOrderedReceiver = class
  public
    Bad, Hits, Inside: Integer;
    [maxSubscribe(TmaxDelivery.Async)]
    procedure Receive(const aValue: Integer);
  end;

  TOverlapReceiver = class
  public
    Gate: TTestGate;
    Inside: Integer;
    [maxSubscribe(TmaxDelivery.Parallel)]
    procedure Receive(const aValue: Integer);
  end;

  TPlainReceiver = class
  public
    Seen: TList<Integer>;
    [maxSubscribe]
    procedure Receive(const aValue: Integer);
  end;

procedure TOrderedReceiver.Receive(const aValue: Integer);
begin
  if TInterlocked.Increment(Inside) <> 1 then
    TInterlocked.Increment(Bad);
  if aValue <> Hits then
    TInterlocked.Increment(Bad);
  TInterlocked.Decrement(Inside);
  TInterlocked.Increment(Hits);
end;

procedure TOverlapReceiver.Receive(const aValue: Integer);
begin
  TInterlocked.Increment(Inside);
  Gate.Release.WaitFor(cWaitMs);
end;

procedure TPlainReceiver.Receive(const aValue: Integer);
begin
  Seen.Add(aValue);
end;

procedure TTestAttributedLane.RunWithScheduler(const aScheduler: IEventNexusScheduler; const aTest: TProc<ImaxBus>);
var
  lBus: ImaxBus;
  lPrevious: IEventNexusScheduler;
begin
  lBus := maxBus;
  lBus.Clear;
  lPrevious := maxGetAsyncScheduler;
  maxSetAsyncScheduler(aScheduler);
  try
    aTest(lBus);
  finally
    lBus.Clear;
    maxSetAsyncScheduler(lPrevious);
  end;
end;

procedure TTestAttributedLane.AsyncMethodKeepsPostOrder;
const
  cPosts = 20000;
begin
  RunWithScheduler(CreateTTaskScheduler,
    procedure(aBus: ImaxBus)
    var
      i: Integer;
      lGroup, lOtherGroup: ImaxSubscription;
      lOther, lReceiver: TOrderedReceiver;
    begin
      lReceiver := TOrderedReceiver.Create;
      lOther := TOrderedReceiver.Create;
      try
        lGroup := AutoSubscribeWaitable(lReceiver);
        for i := 0 to cPosts - 1 do
        begin
          // Other registrations rebuild the list, but this receiver must keep its waiting values.
          if i mod 100 = 0 then
            lOtherGroup := AutoSubscribeWaitable(lOther);
          PostRange(aBus, i, i);
          if i mod 100 = 50 then
            Check(lOtherGroup.WaitAndUnsubscribe(cWaitMs));
        end;
        Check(CountReached(lReceiver.Hits, cPosts));
        CheckEquals(0, lReceiver.Bad, 'An attributed method overlapped or changed order');
        Check(lGroup.WaitAndUnsubscribe(cWaitMs));
      finally
        lOther.Free;
        lReceiver.Free;
      end;
    end);
end;

procedure TTestAttributedLane.ParallelMethodOverlaps;
const
  cPosts = 5;
begin
  RunWithScheduler(CreateTTaskScheduler,
    procedure(aBus: ImaxBus)
    var
      lGroup: ImaxSubscription;
      lReceiver: TOverlapReceiver;
    begin
      lReceiver := TOverlapReceiver.Create;
      lReceiver.Gate := TTestGate.Create;
      try
        lGroup := AutoSubscribeWaitable(lReceiver);
        try
          PostRange(aBus, 1, cPosts);
          Check(CountReached(lReceiver.Inside, cPosts), 'Parallel methods must overlap');
        finally
          lReceiver.Gate.Release.SetEvent;
        end;
        Check(lGroup.WaitAndUnsubscribe(cWaitMs));
      finally
        lReceiver.Gate.Free;
        lReceiver.Free;
      end;
    end);
end;

procedure TTestAttributedLane.ExplicitHandlersRunFirst;
begin
  RunWithScheduler(TInlineScheduler.Create,
    procedure(aBus: ImaxBus)
    var
      lReceiver: TPlainReceiver;
      lSub: ImaxSubscription;
    begin
      lReceiver := TPlainReceiver.Create;
      lReceiver.Seen := TList<Integer>.Create;
      try
        AutoSubscribe(lReceiver);
        PostRange(aBus, 1, 1);
        lSub := maxBusObj(aBus).Subscribe<Integer>(
          procedure(const aValue: Integer)
          begin
            lReceiver.Seen.Add(-aValue);
          end);
        PostRange(aBus, 2, 2);
        CheckEquals(3, lReceiver.Seen.Count);
        CheckEquals(1, lReceiver.Seen[0]);
        CheckEquals(-2, lReceiver.Seen[1], 'An explicit handler comes before attributed methods');
        CheckEquals(2, lReceiver.Seen[2]);
        aBus.Clear;
        PostRange(aBus, 3, 3);
        CheckEquals(3, lReceiver.Seen.Count, 'Clear must remove attributed methods');
      finally
        AutoUnsubscribe(lReceiver);
        lReceiver.Seen.Free;
        lReceiver.Free;
      end;
    end);
end;

procedure TTestAttributedLane.RegistryChangesReachTheNextPost;
begin
  RunWithScheduler(TInlineScheduler.Create,
    procedure(aBus: ImaxBus)
    var
      i: Integer;
      lReceiver: TPlainReceiver;
      lSub: ImaxSubscription;
    begin
      lReceiver := TPlainReceiver.Create;
      lReceiver.Seen := TList<Integer>.Create;
      try
        lSub := maxBusObj(aBus).Subscribe<Integer>(IndexedHandler(0,
          procedure(aIndex, aValue: Integer)
          begin
          end));
        for i := 1 to 50 do
        begin
          PostRange(aBus, 0, 0);
          AutoSubscribe(lReceiver);
          PostRange(aBus, i, i);
          AutoUnsubscribe(lReceiver);
        end;
        CheckEquals(50, lReceiver.Seen.Count);
        for i := 1 to 50 do
          CheckEquals(i, lReceiver.Seen[i - 1]);
        CheckEquals(UInt64(150), maxBusObj(aBus).GetStatsFor<Integer>.DeliveredTotal);
      finally
        AutoUnsubscribe(lReceiver);
        lReceiver.Seen.Free;
        lReceiver.Free;
      end;
    end);
end;

procedure TTestAttributedLane.ClearCancelsWaitingMethods;
var
  lHeld: THeldScheduler;
begin
  lHeld := THeldScheduler.Create;
  RunWithScheduler(lHeld,
    procedure(aBus: ImaxBus)
    var
      lReceiver: TOrderedReceiver;
    begin
      lReceiver := TOrderedReceiver.Create;
      try
        AutoSubscribe(lReceiver);
        PostRange(aBus, 0, 9);
        CheckEquals(1, lHeld.Queue.Count, 'One worker serves the method');
        aBus.Clear;
        lHeld.Drain;
        CheckEquals(0, lReceiver.Hits);
        AutoSubscribe(lReceiver);
        PostRange(aBus, 0, 2);
        lHeld.Drain;
        CheckEquals(3, lReceiver.Hits);
        CheckEquals(0, lReceiver.Bad);
      finally
        AutoUnsubscribe(lReceiver);
        lReceiver.Free;
      end;
    end);
end;

procedure TTestAttributedLane.FreedReceiverIsSkipped;
var
  lHeld: THeldScheduler;
begin
  lHeld := THeldScheduler.Create;
  RunWithScheduler(lHeld,
    procedure(aBus: ImaxBus)
    var
      lDead: TOrderedReceiver;
      lGroup: ImaxSubscription;
      lLive: TOrderedReceiver;
    begin
      lDead := TOrderedReceiver.Create;
      try
        lGroup := AutoSubscribeWaitable(lDead);
        PostRange(aBus, 0, 0);
      finally
        lDead.Free;
      end;
      lLive := TOrderedReceiver.Create;
      try
        AutoSubscribe(lLive);
        PostRange(aBus, 0, 1);
        lHeld.Drain;
        CheckEquals(2, lLive.Hits);
        CheckEquals(UInt64(2), maxBusObj(aBus).GetStatsFor<Integer>.DeliveredTotal, 'A freed receiver must get nothing');
        Check(not lGroup.IsActive, 'The registration of a freed receiver must end');
      finally
        AutoUnsubscribe(lLive);
        lLive.Free;
      end;
    end);
end;

initialization
  TDUnitX.RegisterTestFixture(TTestAttributedLane);
  TDUnitX.RegisterTestFixture(TTestAsyncLane);
  TDUnitX.RegisterTestFixture(TTestTopicClaim);

end.
