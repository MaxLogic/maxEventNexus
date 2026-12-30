unit MaxEventNexus.HookSwap.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.MaxAsync, maxLogic.EventNexus.Threading.RawThread,
  maxLogic.EventNexus.Threading.TTask, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  TSwapScheduler = class(TInterfacedObject, IEventNexusScheduler)
  public
    Started, ReleaseGate, Destroyed: TEvent;
    destructor Destroy; override;
    procedure RunAsync(const aProc: TmaxProc);
    procedure RunDelayed(const aProc: TmaxProc; aDelayUs: Integer);
    procedure RunOnMain(const aProc: TmaxProc);
    function IsMainThread: Boolean;
  end;

  [TestFixture]
  TTestHookSwap = class(TmaxTestCase)
  private
    procedure ReplaceOnWorker(aUsePool: Boolean);
  published
    procedure SchedulerSurvivesConcurrentSwap;
    procedure MaxAsyncWorkerCanReleaseScheduler;
    procedure TTaskWorkerCanReleaseScheduler;
    procedure ObserverCanUninstall;
    procedure NoDuplicateOrLostDispatch;
  end;

implementation

destructor TSwapScheduler.Destroy;
begin
  if Destroyed <> nil then
    Destroyed.SetEvent;
  inherited;
end;

procedure TSwapScheduler.RunAsync(const aProc: TmaxProc);
var
  lRelease: TEvent;
begin
  lRelease := ReleaseGate;
  if Started <> nil then
  begin
    Started.SetEvent;
    lRelease.WaitFor(10000);
  end;
  aProc();
end;

procedure TSwapScheduler.RunDelayed(const aProc: TmaxProc; aDelayUs: Integer);
begin
  RunAsync(aProc);
end;

procedure TSwapScheduler.RunOnMain(const aProc: TmaxProc);
begin
  RunAsync(aProc);
end;

function TSwapScheduler.IsMainThread: Boolean;
begin
  Result := False;
end;

procedure InstallGate(aStarted, aRelease, aDestroyed: TEvent);
var
  lScheduler: TSwapScheduler;
begin
  lScheduler := TSwapScheduler.Create;
  lScheduler.Started := aStarted;
  lScheduler.ReleaseGate := aRelease;
  lScheduler.Destroyed := aDestroyed;
  maxSetAsyncScheduler(lScheduler);
end;

procedure TTestHookSwap.SchedulerSurvivesConcurrentSwap;
var
  lBus: ImaxBus;
  lSub: ImaxSubscription;
  lPrevious: IEventNexusScheduler;
  lGate: TTestGate;
  lThread: TThread;
  lHits: Integer;
begin
  lHits := 0;
  lBus := maxBus;
  lPrevious := maxGetAsyncScheduler;
  lGate := TTestGate.Create;
  try
    InstallGate(lGate.Started, lGate.Release, lGate.Done);
    lSub := lBus.SubscribeNamed('swap',
      procedure
      begin
        TInterlocked.Increment(lHits);
      end, TmaxDelivery.Async);
    lThread := NewTestWorker(
      procedure
      begin
        lBus.PostNamed('swap');
      end);
    try
      lThread.Start;
      Check(lGate.Started.WaitFor(5000) = wrSignaled);
      maxSetAsyncScheduler(TSwapScheduler.Create);
      Check(lGate.Done.WaitFor(0) = wrTimeout, 'Scheduler released inside RunAsync');
      lGate.Release.SetEvent;
      lThread.WaitFor;
      Check(lThread.FatalException = nil);
      Check(lGate.Done.WaitFor(5000) = wrSignaled);
      lBus.PostNamed('swap');
      CheckEquals(2, lHits);
    finally
      lGate.Release.SetEvent;
      lThread.Free;
    end;
  finally
    lSub := nil;
    maxSetAsyncScheduler(lPrevious);
    lGate.Free;
  end;
end;

procedure InstallWorker(aUsePool: Boolean);
begin
  if aUsePool then
    maxSetAsyncScheduler(CreateTTaskScheduler)
  else
    maxSetAsyncScheduler(CreateMaxAsyncScheduler);
end;

type
  // A timed-out callback still owns its events through the captured interface.
  TSwapEvents = class(TInterfacedObject)
  public
    Gate: TTestGate;
    Submitted: TEvent;
    constructor Create;
    destructor Destroy; override;
  end;

constructor TSwapEvents.Create;
begin
  inherited Create;
  Gate := TTestGate.Create;
  Submitted := TEvent.Create(nil, True, False, '');
end;

destructor TSwapEvents.Destroy;
begin
  Submitted.Free;
  Gate.Free;
  inherited;
end;

function DrainSubscriptions(const aSubs: array of ImaxSubscription): Boolean;
var
  lSub: ImaxSubscription;
begin
  Result := True;
  for lSub in aSubs do
    if (lSub <> nil) and not lSub.WaitAndUnsubscribe(5000) then
      Result := False;
end;

procedure TTestHookSwap.ReplaceOnWorker(aUsePool: Boolean);
var
  lBus: ImaxBus;
  lPrevious: IEventNexusScheduler;
  lSubs: array[1..2] of ImaxSubscription;
  lState: TSwapEvents;
  lEvents: IInterface;
  lDrained: Boolean;
  lHits, lTimedOut: Integer;
begin
  lHits := 0;
  lTimedOut := 0;
  lBus := maxBus;
  lBus.Clear;
  lPrevious := maxGetAsyncScheduler;
  lState := TSwapEvents.Create;
  lEvents := lState;
  try
    InstallWorker(aUsePool);
    lSubs[1] := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        if (aValue = 1) and ((lEvents as TSwapEvents).Submitted.WaitFor(10000) <> wrSignaled) then
          TInterlocked.Increment(lTimedOut);
        TInterlocked.Increment(lHits);
      end, Background);
    lSubs[2] := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        TInterlocked.Increment(lHits);
        if aValue = 1 then
        begin
          (lEvents as TSwapEvents).Gate.Started.SetEvent;
          if (lEvents as TSwapEvents).Gate.Release.WaitFor(10000) <> wrSignaled then
            TInterlocked.Increment(lTimedOut);
        end else begin
          (lEvents as TSwapEvents).Gate.Done.SetEvent;
        end;
      end, Background);
    maxBusObj(lBus).Post<Integer>(1);
    lState.Submitted.SetEvent;
    Check(lState.Gate.Started.WaitFor(5000) = wrSignaled, 'Background handler did not start');
    maxSetAsyncScheduler(TmaxRawThreadScheduler.Create);
    maxBusObj(lBus).Post<Integer>(2);
    lState.Gate.Release.SetEvent;
    Check(lState.Gate.Done.WaitFor(5000) = wrSignaled, 'Second batch stalled during worker shutdown');
    CheckEquals(0, lTimedOut, 'Replacement waited on the held worker');
    CheckEquals(4, lHits);
  finally
    lState.Gate.Release.SetEvent;
    lState.Submitted.SetEvent;
    lDrained := DrainSubscriptions(lSubs);
    maxSetAsyncScheduler(lPrevious);
    lBus.Clear;
  end;
  Check(lDrained, 'Handler did not finish during scheduler swap');
end;

procedure TTestHookSwap.MaxAsyncWorkerCanReleaseScheduler;
begin
  ReplaceOnWorker(False);
end;

procedure TTestHookSwap.TTaskWorkerCanReleaseScheduler;
begin
  ReplaceOnWorker(True);
end;

procedure TTestHookSwap.ObserverCanUninstall;
var
  lBus: ImaxBus;
  lTrace, lMetric, lHits: Integer;
  lPeer: TThread;
  lTraceBefore, lMetricBefore: Integer;
  lSub: ImaxSubscription;
begin
  lHits := 0;
  lTrace := 0;
  lMetric := 0;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lSub := lBus.SubscribeNamed('self',
    procedure
    begin
      Inc(lHits);
    end);
  try
    maxSetDispatchTrace(
      procedure(const aTrace: TmaxDispatchTrace)
      begin
        maxSetDispatchTrace(nil);
        TInterlocked.Increment(lTrace);
      end);
    maxSetMetricCallback(
      procedure(const aName: string; const aStats: TmaxTopicStats)
      begin
        maxSetMetricCallback(nil);
        TInterlocked.Increment(lMetric);
      end);
    lPeer := TThread.CreateAnonymousThread(
      procedure
      begin
        lBus.PostNamed('self');
      end);
    lPeer.FreeOnTerminate := False;
    try
      lPeer.Start;
      lBus.PostNamed('self');
      lPeer.WaitFor;
      Check(lPeer.FatalException = nil);
    finally
      lPeer.Free;
    end;
    lTraceBefore := lTrace;
    lMetricBefore := lMetric;
    lBus.PostNamed('self');
    CheckEquals(lTraceBefore, lTrace);
    CheckEquals(lMetricBefore, lMetric);
    CheckEquals(3, lHits);
    Check((lTrace >= 1) and (lTrace <= 2));
    Check((lMetric >= 1) and (lMetric <= 2));
  finally
    maxSetMetricCallback(nil);
    maxSetDispatchTrace(nil);
    lSub.Unsubscribe;
  end;
end;

procedure TTestHookSwap.NoDuplicateOrLostDispatch;
var
  lBus: ImaxBus;
  lPrevious: IEventNexusScheduler;
  lSub: ImaxSubscription;
  lHits, i: Integer;
  lThread: TThread;
  lFirst, lSecond: IEventNexusScheduler;
begin
  lHits := 0;
  lBus := maxBus;
  lPrevious := maxGetAsyncScheduler;
  lFirst := TSwapScheduler.Create;
  lSecond := TSwapScheduler.Create;
  maxSetAsyncScheduler(lFirst);
  lSub := lBus.SubscribeNamed('switch',
    procedure
    begin
      TInterlocked.Increment(lHits);
    end, TmaxDelivery.Async);
  lThread := TThread.CreateAnonymousThread(
    procedure
    var
      j: Integer;
    begin
      for j := 1 to 1000 do
        lBus.PostNamed('switch');
    end);
  lThread.FreeOnTerminate := False;
  try
    lThread.Start;
    for i := 1 to 500 do
    begin
      maxSetAsyncScheduler(lSecond);
      maxSetAsyncScheduler(lFirst);
    end;
    lThread.WaitFor;
    Check(lThread.FatalException = nil);
    CheckEquals(1000, lHits);
  finally
    lThread.Free;
    lSub.Unsubscribe;
    maxSetAsyncScheduler(lPrevious);
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestHookSwap);

end.
