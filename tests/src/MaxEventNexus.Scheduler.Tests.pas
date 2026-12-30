unit MaxEventNexus.Scheduler.Tests;

{$DEFINE max_DELPHI}

interface

uses
  // RTL
  System.Classes, System.Diagnostics, System.Generics.Collections, System.SyncObjs, System.SysUtils, System.Threading,
  // Third-party
  DUnitX.TestFramework, MaxEventNexus.Testing,
  // Project
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.MaxAsync, maxLogic.EventNexus.Threading.RawThread,
  maxLogic.EventNexus.Threading.TTask;

type
  {$M+}
  TTestSchedulerContracts = class(TmaxTestCase)
  private
    procedure CheckPoolLimits(const aPool: IEventNexusScheduler);
  published
    procedure MaxAsyncEnqueueFailureFallsBackOffThread;
    procedure MaxAsyncWorkersSurviveAFullQueue;
    procedure RejectedDueThreadStillDelivers;
    procedure ReleaseLastDeadline;
    procedure ReplaceDelayedPool;
    procedure PoolStartsSmallAndGrows;
    procedure MaxAsyncDelayedSubmissionFailureFallsBackOffThread;
    procedure RawThreadCreatesDedicatedThreadsForAsyncAndDelayedWork;
    procedure RawThreadRuntimeDelayConversionRoundsUpSubMillisecondWork;
    procedure RuntimeDelayContractAcrossSchedulers;
    procedure PositiveSubMillisecondDelaysRoundUpAcrossSchedulers;
    procedure ZeroWindowCoalesceRequestsPositiveDelayAcrossShippedSchedulers;
    procedure RawThreadZeroWindowClearKeepsStaleFlushInert;
  end;
  {$M-}

  TRecordingScheduler = class(TInterfacedObject, IEventNexusScheduler)
  private
    fDelayedCallCount: Integer;
    fInner: IEventNexusScheduler;
    fLastDelayUs: Integer;
  public
    constructor Create(const aInner: IEventNexusScheduler);
    function DelayedCallCount: Integer;
    function LastDelayUs: Integer;
    procedure RunAsync(const aProc: TmaxProc);
    procedure RunOnMain(const aProc: TmaxProc);
    procedure RunDelayed(const aProc: TmaxProc; aDelayUs: Integer);
    function IsMainThread: Boolean;
  end;

  TTestableMaxAsyncScheduler = class(TmaxAsyncScheduler)
  public
    class function DelayUsToDelayMsForTest(aDelayUs: Integer): Integer; static;
  end;

  TTestableTTaskScheduler = class(TmaxTTaskScheduler)
  public
    class function DelayUsToDelayMsForTest(aDelayUs: Integer): Integer; static;
  end;

  TTestableRawThreadScheduler = class(TmaxRawThreadScheduler)
  strict private
    class var fCreatedThreadCount: Integer;
    class var fLastDelayMs: Integer;
  protected
    function ResolveDelayMs(aDelayUs: Integer): Integer; override;
    function CreateProcThread(const aProc: TmaxProc; aDelayMs: Integer): TThread; override;
  public
    class function DelayUsToDelayMsForTest(aDelayUs: Integer): Integer; static;
    class function CreatedThreadCount: Integer; static;
    class function LastDelayMs: Integer; static;
    class procedure ResetCreatedThreadCount; static;
  end;

  TRejectDueThread = class(TmaxRawThreadScheduler)
  protected
    function CreateProcThread(const aProc: TmaxProc; aDelayMs: Integer): TThread; override;
  end;

  TGatedRawThreadScheduler = class(TTestableRawThreadScheduler)
  private
    fCompleted: TArray<TEvent>;
    fNextSlot: Integer;
    fRelease: TArray<TEvent>;
    fStarted: TArray<TEvent>;
  protected
    function CreateProcThread(const aProc: TmaxProc; aDelayMs: Integer): TThread; override;
  public
    constructor Create(aSlotCount: Integer);
    destructor Destroy; override;
    procedure ReleaseAll;
    procedure ReleaseSlot(aSlot: Integer);
    function WaitUntilCompleted(aSlot: Integer; aTimeoutMs: Cardinal): Boolean;
    function WaitUntilStarted(aSlot: Integer; aTimeoutMs: Cardinal): Boolean;
  end;

  TFaultingMaxAsyncScheduler = class(TTestableMaxAsyncScheduler)
  private
    fFailEnqueue: Boolean;
    fFailSubmit: Boolean;
  protected
    procedure EnqueueWork(const aProc: TmaxProc); override;
    procedure SubmitDelayedWork(const aProc: TmaxProc; aDelayMs: Integer); override;
  public
    constructor Create(aFailEnqueue: Boolean; aFailSubmit: Boolean);
  end;

implementation

constructor TRecordingScheduler.Create(const aInner: IEventNexusScheduler);
begin
  inherited Create;
  fInner := aInner;
  fLastDelayUs := -1;
end;

function TRecordingScheduler.DelayedCallCount: Integer;
begin
  Result := TInterlocked.CompareExchange(fDelayedCallCount, 0, 0);
end;

function TRecordingScheduler.LastDelayUs: Integer;
begin
  Result := TInterlocked.CompareExchange(fLastDelayUs, 0, 0);
end;

procedure TRecordingScheduler.RunAsync(const aProc: TmaxProc);
begin
  fInner.RunAsync(aProc);
end;

procedure TRecordingScheduler.RunOnMain(const aProc: TmaxProc);
begin
  fInner.RunOnMain(aProc);
end;

procedure TRecordingScheduler.RunDelayed(const aProc: TmaxProc; aDelayUs: Integer);
begin
  TInterlocked.Increment(fDelayedCallCount);
  TInterlocked.Exchange(fLastDelayUs, aDelayUs);
  fInner.RunDelayed(aProc, aDelayUs);
end;

function TRecordingScheduler.IsMainThread: Boolean;
begin
  Result := fInner.IsMainThread;
end;

class function TTestableMaxAsyncScheduler.DelayUsToDelayMsForTest(aDelayUs: Integer): Integer;
begin
  Result := DelayUsToDelayMs(aDelayUs);
end;

class function TTestableTTaskScheduler.DelayUsToDelayMsForTest(aDelayUs: Integer): Integer;
begin
  Result := DelayUsToDelayMs(aDelayUs);
end;

class function TTestableRawThreadScheduler.DelayUsToDelayMsForTest(aDelayUs: Integer): Integer;
begin
  Result := DelayUsToDelayMs(aDelayUs);
end;

function TTestableRawThreadScheduler.CreateProcThread(const aProc: TmaxProc; aDelayMs: Integer): TThread;
begin
  TInterlocked.Increment(fCreatedThreadCount);
  Result := inherited CreateProcThread(aProc, aDelayMs);
end;

function TTestableRawThreadScheduler.ResolveDelayMs(aDelayUs: Integer): Integer;
begin
  Result := inherited ResolveDelayMs(aDelayUs);
  TInterlocked.Exchange(fLastDelayMs, Result);
end;

class function TTestableRawThreadScheduler.CreatedThreadCount: Integer;
begin
  Result := TInterlocked.CompareExchange(fCreatedThreadCount, 0, 0);
end;

class function TTestableRawThreadScheduler.LastDelayMs: Integer;
begin
  Result := TInterlocked.CompareExchange(fLastDelayMs, 0, 0);
end;

class procedure TTestableRawThreadScheduler.ResetCreatedThreadCount;
begin
  TInterlocked.Exchange(fCreatedThreadCount, 0);
  TInterlocked.Exchange(fLastDelayMs, -1);
end;

constructor TGatedRawThreadScheduler.Create(aSlotCount: Integer);
var
  i: Integer;
begin
  inherited Create;
  if aSlotCount < 1 then
    aSlotCount := 1;
  SetLength(fCompleted, aSlotCount);
  SetLength(fStarted, aSlotCount);
  SetLength(fRelease, aSlotCount);
  for i := 0 to Pred(aSlotCount) do
  begin
    fCompleted[i] := TEvent.Create(nil, True, False, '');
    fStarted[i] := TEvent.Create(nil, True, False, '');
    fRelease[i] := TEvent.Create(nil, True, False, '');
  end;
  fNextSlot := 0;
end;

destructor TGatedRawThreadScheduler.Destroy;
var
  i: Integer;
begin
  ReleaseAll;
  for i := 0 to High(fRelease) do
  begin
    fCompleted[i].Free;
    fRelease[i].Free;
    fStarted[i].Free;
  end;
  inherited Destroy;
end;

function TGatedRawThreadScheduler.CreateProcThread(const aProc: TmaxProc; aDelayMs: Integer): TThread;
var
  lSlot: Integer;
begin
  lSlot := TInterlocked.Increment(fNextSlot) - 1;
  if (lSlot < 0) or (lSlot >= Length(fStarted)) then
    raise Exception.CreateFmt('Unexpected gated raw-thread slot %d', [lSlot]);

  Result := inherited CreateProcThread(
    procedure
    begin
      fStarted[lSlot].SetEvent;
      fRelease[lSlot].WaitFor(5000);
      try
        if Assigned(aProc) then
          aProc();
      finally
        fCompleted[lSlot].SetEvent;
      end;
    end,
    aDelayMs);
end;

procedure TGatedRawThreadScheduler.ReleaseAll;
var
  i: Integer;
begin
  for i := 0 to High(fRelease) do
    fRelease[i].SetEvent;
end;

procedure TGatedRawThreadScheduler.ReleaseSlot(aSlot: Integer);
begin
  if (aSlot < 0) or (aSlot >= Length(fRelease)) then
    raise Exception.CreateFmt('Invalid gated raw-thread slot %d', [aSlot]);
  fRelease[aSlot].SetEvent;
end;

function TGatedRawThreadScheduler.WaitUntilCompleted(aSlot: Integer; aTimeoutMs: Cardinal): Boolean;
begin
  if (aSlot < 0) or (aSlot >= Length(fCompleted)) then
    raise Exception.CreateFmt('Invalid gated raw-thread slot %d', [aSlot]);
  Result := fCompleted[aSlot].WaitFor(aTimeoutMs) = wrSignaled;
end;

function TGatedRawThreadScheduler.WaitUntilStarted(aSlot: Integer; aTimeoutMs: Cardinal): Boolean;
begin
  if (aSlot < 0) or (aSlot >= Length(fStarted)) then
    raise Exception.CreateFmt('Invalid gated raw-thread slot %d', [aSlot]);
  Result := fStarted[aSlot].WaitFor(aTimeoutMs) = wrSignaled;
end;

constructor TFaultingMaxAsyncScheduler.Create(aFailEnqueue: Boolean; aFailSubmit: Boolean);
begin
  inherited Create;
  fFailEnqueue := aFailEnqueue;
  fFailSubmit := aFailSubmit;
end;

procedure TFaultingMaxAsyncScheduler.EnqueueWork(const aProc: TmaxProc);
begin
  if fFailEnqueue then
    raise Exception.Create('enqueue failed');
  inherited EnqueueWork(aProc);
end;

procedure TFaultingMaxAsyncScheduler.SubmitDelayedWork(const aProc: TmaxProc; aDelayMs: Integer);
begin
  if fFailSubmit then
    raise Exception.Create('submit failed');
  inherited SubmitDelayedWork(aProc, aDelayMs);
end;

type
  TDeadlinePayload = class(TInterfacedObject)
    Notify: TmaxProc;
    destructor Destroy; override;
  end;

  TObservedPool = class(TmaxTTaskScheduler)
    Notify: TmaxProc;
    destructor Destroy; override;
  end;

  TObservedAsync = class(TmaxAsyncScheduler)
    Notify: TmaxProc;
    destructor Destroy; override;
  end;

destructor TDeadlinePayload.Destroy;
begin
  Notify();
  inherited;
end;

destructor TObservedPool.Destroy;
var
  lNotify: TmaxProc;
begin
  lNotify := Notify;
  inherited;
  lNotify();
end;

destructor TObservedAsync.Destroy;
var
  lNotify: TmaxProc;
begin
  lNotify := Notify;
  inherited;
  lNotify();
end;

function ObservedScheduler(aPool: Boolean; const aNotify: TmaxProc): IEventNexusScheduler;
var
  lAsync: TObservedAsync;
  lPool: TObservedPool;
begin
  if aPool then
  begin
    lPool := TObservedPool.Create;
    lPool.Notify := aNotify;
    Result := lPool;
  end else begin
    lAsync := TObservedAsync.Create;
    lAsync.Notify := aNotify;
    Result := lAsync;
  end;
end;

function AwaitFlag(var aFlag: Integer): Boolean;
var
  lWatch: TStopwatch;
begin
  lWatch := TStopwatch.StartNew;
  while (TInterlocked.CompareExchange(aFlag, 0, 0) = 0) and (lWatch.ElapsedMilliseconds < 5000) do
    TThread.Sleep(1);
  Result := TInterlocked.CompareExchange(aFlag, 0, 0) <> 0;
end;

procedure PostPayload(const aBus: ImaxBus; const aNotify: TmaxProc);
var
  lItem: TDeadlinePayload;
  lPayload: IInterface;
begin
  lItem := TDeadlinePayload.Create;
  lItem.Notify := aNotify;
  lPayload := lItem;
  maxBusObj(aBus).PostDelayed<IInterface>(lPayload, 5);
end;

procedure TTestSchedulerContracts.CheckPoolLimits(const aPool: IEventNexusScheduler);
var
  lMinimum, lMaximum, lReady: Integer;
begin
  lReady := 0;
  aPool.RunAsync(
    procedure
    var
      lStats: TThreadPoolStats;
    begin
      lStats := TThreadPoolStats.Current;
      lMinimum := lStats.MinLimitWorkerThreadCount;
      lMaximum := lStats.MaxLimitWorkerThreadCount;
      TInterlocked.Exchange(lReady, 1);
    end);
  Check(AwaitFlag(lReady));
  CheckEquals(2, lMinimum, 'A single callback must not start a worker per CPU');
  if TThread.ProcessorCount >= 2 then
    CheckEquals(2 * TThread.ProcessorCount, lMaximum);
end;

procedure TTestSchedulerContracts.PoolStartsSmallAndGrows;
var
  lPool: IEventNexusScheduler;
  lStarted, lRelease, lThird, lBoth, lTimeout: Integer;
  lBlock: TmaxProc;
begin
  lStarted := 0;
  lRelease := 0;
  lThird := 0;
  lBoth := 0;
  lTimeout := 0;
  lPool := CreateTTaskScheduler;
  CheckPoolLimits(lPool);
  if TThread.ProcessorCount < 2 then
    Exit;
  lBlock :=
    procedure
    var
      lWatch: TStopwatch;
    begin
      lWatch := TStopwatch.StartNew;
      if TInterlocked.Increment(lStarted) = 2 then
        TInterlocked.Exchange(lBoth, 1);
      while TInterlocked.CompareExchange(lRelease, 0, 0) = 0 do
      begin
        if lWatch.ElapsedMilliseconds > 20000 then
        begin
          TInterlocked.Exchange(lTimeout, 1);
          Exit;
        end;
        TThread.Sleep(1);
      end;
    end;
  try
    lPool.RunAsync(lBlock);
    lPool.RunAsync(lBlock);
    Check(AwaitFlag(lBoth));
    lPool.RunAsync(
      procedure
      begin
        if TTask.CurrentTask <> nil then
          TInterlocked.Exchange(lThird, 1);
      end);
    Check(AwaitFlag(lThird), 'Independent work stalled behind two workers');
    CheckEquals(0, TInterlocked.CompareExchange(lTimeout, 0, 0));
  finally
    TInterlocked.Exchange(lRelease, 1);
  end;
end;

procedure TTestSchedulerContracts.ReleaseLastDeadline;
  procedure Verify(const aScheduler: IEventNexusScheduler);
  var
    lDelivered, lReleased: Integer;
    lBus: ImaxBus;
    lSub: ImaxSubscription;
  begin
    lDelivered := 0;
    lReleased := 0;
    lBus := TmaxBus.Create(aScheduler);
    lSub := maxBusObj(lBus).Subscribe<IInterface>(
      procedure(const aValue: IInterface)
      begin
        TInterlocked.Increment(lDelivered);
      end);
    PostPayload(lBus, procedure begin TInterlocked.Increment(lReleased); end);
    Check(AwaitFlag(lDelivered));
    Check(AwaitFlag(lReleased), 'Idle timer retained its last payload');
    Check(lSub.WaitAndUnsubscribe(5000));
  end;
begin
  Verify(TmaxRawThreadScheduler.Create);
  Verify(CreateTTaskScheduler);
  Verify(CreateMaxAsyncScheduler);
end;

procedure TTestSchedulerContracts.ReplaceDelayedPool;
  procedure Verify(aPool: Boolean);
  var
    lStarted, lRelease, lDestroyed, lNext: Integer;
    lScheduler: IEventNexusScheduler;
  begin
    lStarted := 0;
    lRelease := 0;
    lNext := 0;
    lDestroyed := 0;
    lScheduler := ObservedScheduler(aPool, procedure begin TInterlocked.Increment(lDestroyed); end);
    lScheduler.RunDelayed(
      procedure
      begin
        TInterlocked.Increment(lStarted);
        AwaitFlag(lRelease);
      end, 1000);
    try
      Check(AwaitFlag(lStarted));
      lScheduler := TmaxRawThreadScheduler.Create;
      lScheduler.RunDelayed(procedure begin TInterlocked.Increment(lNext); end, 1000);
      Check(AwaitFlag(lNext), 'Replacement did not run');
    finally
      TInterlocked.Increment(lRelease);
    end;
    Check(AwaitFlag(lDestroyed), 'Replaced scheduler did not finish destruction');
    TInterlocked.Exchange(lNext, 0);
    lScheduler.RunDelayed(procedure begin TInterlocked.Increment(lNext); end, 1000);
    Check(AwaitFlag(lNext));
  end;
begin
  Verify(True);
  Verify(False);
end;

function TRejectDueThread.CreateProcThread(const aProc: TmaxProc; aDelayMs: Integer): TThread;
begin
  raise Exception.Create('Rejected raw worker');
end;

procedure TTestSchedulerContracts.RejectedDueThreadStillDelivers;
var
  lDone: TEvent;
  lScheduler: IEventNexusScheduler;
begin
  lDone := TEvent.Create(nil, True, False, '');
  try
    lScheduler := TRejectDueThread.Create;
    lScheduler.RunDelayed(procedure begin lDone.SetEvent; end, 1000);
    Check(lDone.WaitFor(3000) = wrSignaled, 'Due callback lost after worker rejection');
  finally
    lDone.Free;
  end;
end;

function CountReached(const aCount: TFunc<Integer>; aExpected: Integer): Boolean;
begin
  Result := TSpinWait.SpinUntil(
    function: Boolean
    begin
      Result := aCount() = aExpected;
    end, 10000);
end;

// Occupies every worker of the scheduler until the result is called. Then each of them submits aProc.
// The workers share only captured variables, so a late one is safe after a failed test.
function HoldWorkers(const aScheduler: IEventNexusScheduler; aCount: Integer; const aProc: TmaxProc): TmaxProc;
var
  i, lReady, lReleased: Integer;
begin
  lReady := 0;
  lReleased := 0;
  Result :=
    procedure
    begin
      TInterlocked.Exchange(lReleased, 1);
    end;
  for i := 1 to aCount do
  begin
    // One at a time, because a worker takes several waiting tasks at once.
    aScheduler.RunAsync(
      procedure
      begin
        TInterlocked.Increment(lReady);
        while TInterlocked.CompareExchange(lReleased, 0, 0) = 0 do
          TThread.Sleep(1);
        aScheduler.RunAsync(aProc);
      end);
    if not CountReached(
      function: Integer
      begin
        Result := TInterlocked.CompareExchange(lReady, 0, 0);
      end, i) then
    begin
      Result();
      Assert.Fail('The pool never started every worker');
    end;
  end;
end;

// Every worker submits while the queue is full, as busy Async topics do at the end of a turn.
procedure TTestSchedulerContracts.MaxAsyncWorkersSurviveAFullQueue;
var
  i, lCapacity, lDone, lWorkers: Integer;
  lCount, lRelease: TmaxProc;
  lScheduler: IEventNexusScheduler;
begin
  // The limits of the adapter.
  lWorkers := TThread.ProcessorCount;
  if lWorkers < 2 then
    lWorkers := 2;
  lCapacity := 1024;
  while lCapacity < lWorkers * 256 do
    lCapacity := lCapacity * 2;
  lDone := 0;
  lCount :=
    procedure
    begin
      TInterlocked.Increment(lDone);
    end;
  lScheduler := CreateMaxAsyncScheduler;
  lRelease := HoldWorkers(lScheduler, lWorkers, lCount);
  for i := 1 to lCapacity do
    lScheduler.RunAsync(lCount);
  lRelease();
  Check(CountReached(
    function: Integer
    begin
      Result := TInterlocked.CompareExchange(lDone, 0, 0);
    end, lWorkers + lCapacity), 'Every worker waits for a free place that only a worker can make');
end;

procedure TTestSchedulerContracts.MaxAsyncEnqueueFailureFallsBackOffThread;
var
  lDone: TEvent;
  lMainId: TThreadID;
  lWorkerId: TThreadID;
  lScheduler: IEventNexusScheduler;
begin
  lDone := TEvent.Create(nil, True, False, '');
  try
    lMainId := TThread.CurrentThread.ThreadID;
    lWorkerId := lMainId;
    lScheduler := TFaultingMaxAsyncScheduler.Create(True, False);
    lScheduler.RunAsync(
      procedure
      begin
        lWorkerId := TThread.CurrentThread.ThreadID;
        lDone.SetEvent;
      end);
    Check(lDone.WaitFor(1000) = wrSignaled, 'maxAsync enqueue fallback timed out');
    Check(lWorkerId <> lMainId, 'maxAsync enqueue fallback should preserve async semantics');
  finally
    lDone.Free;
  end;
end;

procedure TTestSchedulerContracts.MaxAsyncDelayedSubmissionFailureFallsBackOffThread;
const
  cDelayUs = 80000;
var
  lDone: TEvent;
  lElapsedMs: UInt64;
  lMainId: TThreadID;
  lStopwatch: TStopwatch;
  lWorkerId: TThreadID;
  lScheduler: IEventNexusScheduler;
begin
  lDone := TEvent.Create(nil, True, False, '');
  try
    lMainId := TThread.CurrentThread.ThreadID;
    lWorkerId := lMainId;
    lScheduler := TFaultingMaxAsyncScheduler.Create(False, True);
    lStopwatch := TStopwatch.StartNew;
    lScheduler.RunDelayed(
      procedure
      begin
        lWorkerId := TThread.CurrentThread.ThreadID;
        lDone.SetEvent;
      end,
      cDelayUs);
    Check(lDone.WaitFor(20) = wrTimeout, 'maxAsync delayed fallback collapsed the delay boundary');
    Check(lDone.WaitFor(1000) = wrSignaled, 'maxAsync delayed fallback timed out');
    lElapsedMs := lStopwatch.ElapsedMilliseconds;
    Check(lElapsedMs >= 60, Format('maxAsync delayed fallback fired too quickly (%dms)', [lElapsedMs]));
    Check(lWorkerId <> lMainId, 'maxAsync delayed fallback should preserve async semantics');
  finally
    lDone.Free;
  end;
end;

procedure TTestSchedulerContracts.RawThreadCreatesDedicatedThreadsForAsyncAndDelayedWork;
var
  lAsyncDone: TEvent;
  lDelayedDone: TEvent;
  lScheduler: IEventNexusScheduler;
begin
  lAsyncDone := TEvent.Create(nil, True, False, '');
  lDelayedDone := TEvent.Create(nil, True, False, '');
  try
    TTestableRawThreadScheduler.ResetCreatedThreadCount;
    lScheduler := TTestableRawThreadScheduler.Create;
    lScheduler.RunAsync(
      procedure
      begin
        lAsyncDone.SetEvent;
      end);
    lScheduler.RunDelayed(
      procedure
      begin
        lDelayedDone.SetEvent;
      end,
      1000);
    Check(lAsyncDone.WaitFor(1000) = wrSignaled, 'RawThread async work timed out');
    Check(lDelayedDone.WaitFor(1000) = wrSignaled, 'RawThread delayed work timed out');
    CheckEquals(2, TTestableRawThreadScheduler.CreatedThreadCount,
      'RawThread should create a dedicated TThread for async and delayed work');
  finally
    lAsyncDone.Free;
    lDelayedDone.Free;
  end;
end;

procedure TTestSchedulerContracts.RawThreadRuntimeDelayConversionRoundsUpSubMillisecondWork;
var
  lDone: TEvent;
  lScheduler: IEventNexusScheduler;
begin
  lDone := TEvent.Create(nil, True, False, '');
  try
    TTestableRawThreadScheduler.ResetCreatedThreadCount;
    lScheduler := TTestableRawThreadScheduler.Create;
    lScheduler.RunDelayed(
      procedure
      begin
        lDone.SetEvent;
      end,
      1);
    Check(lDone.WaitFor(1000) = wrSignaled, 'RawThread delayed work timed out');
    CheckEquals(1, TTestableRawThreadScheduler.LastDelayMs,
      'RawThread runtime delay conversion should round positive sub-millisecond delays up to 1 ms');
  finally
    lDone.Free;
  end;
end;

procedure TTestSchedulerContracts.RuntimeDelayContractAcrossSchedulers;
  procedure AssertZeroDelayCompletes(const aName: string; const aScheduler: IEventNexusScheduler);
  var
    lDone: TEvent;
  begin
    lDone := TEvent.Create(nil, True, False, '');
    try
      aScheduler.RunDelayed(
        procedure
        begin
          lDone.SetEvent;
        end,
        0);
      Check(lDone.WaitFor(1000) = wrSignaled, aName + ' zero delay did not complete');
    finally
      lDone.Free;
    end;
  end;

  procedure AssertPositiveDelayStaysDeferred(const aName: string; const aScheduler: IEventNexusScheduler);
  var
    lDone: TEvent;
    lRanBeforeReturn: Boolean;
    lReturned: Boolean;
  begin
    lDone := TEvent.Create(nil, True, False, '');
    try
      lRanBeforeReturn := False;
      lReturned := False;
      aScheduler.RunDelayed(
        procedure
        begin
          if not lReturned then
            lRanBeforeReturn := True;
          lDone.SetEvent;
        end,
        1);
      lReturned := True;
      Check(not lRanBeforeReturn, aName + ' positive sub-millisecond delay executed inline');
      Check(lDone.WaitFor(1000) = wrSignaled, aName + ' positive sub-millisecond delay did not complete');
    finally
      lDone.Free;
    end;
  end;
begin
  AssertZeroDelayCompletes('maxAsync', TTestableMaxAsyncScheduler.Create);
  AssertZeroDelayCompletes('TTask', TTestableTTaskScheduler.Create);
  AssertZeroDelayCompletes('raw-thread', TTestableRawThreadScheduler.Create);
  AssertPositiveDelayStaysDeferred('maxAsync', TTestableMaxAsyncScheduler.Create);
  AssertPositiveDelayStaysDeferred('TTask', TTestableTTaskScheduler.Create);
  AssertPositiveDelayStaysDeferred('raw-thread', TTestableRawThreadScheduler.Create);
end;

procedure TTestSchedulerContracts.PositiveSubMillisecondDelaysRoundUpAcrossSchedulers;
  procedure AssertRoundedDelay(const aName: string; aActual: Integer);
  begin
    CheckEquals(1, aActual, aName + ' should round positive sub-millisecond delay up to 1 ms');
  end;
begin
  CheckEquals(0, TTestableMaxAsyncScheduler.DelayUsToDelayMsForTest(-1));
  CheckEquals(0, TTestableTTaskScheduler.DelayUsToDelayMsForTest(-1));
  CheckEquals(0, TTestableRawThreadScheduler.DelayUsToDelayMsForTest(-1));
  CheckEquals(0, TTestableMaxAsyncScheduler.DelayUsToDelayMsForTest(0));
  CheckEquals(0, TTestableTTaskScheduler.DelayUsToDelayMsForTest(0));
  CheckEquals(0, TTestableRawThreadScheduler.DelayUsToDelayMsForTest(0));
  AssertRoundedDelay('maxAsync', TTestableMaxAsyncScheduler.DelayUsToDelayMsForTest(1));
  AssertRoundedDelay('TTask', TTestableTTaskScheduler.DelayUsToDelayMsForTest(1));
  AssertRoundedDelay('raw-thread', TTestableRawThreadScheduler.DelayUsToDelayMsForTest(1));
  AssertRoundedDelay('maxAsync', TTestableMaxAsyncScheduler.DelayUsToDelayMsForTest(999));
  AssertRoundedDelay('TTask', TTestableTTaskScheduler.DelayUsToDelayMsForTest(999));
  AssertRoundedDelay('raw-thread', TTestableRawThreadScheduler.DelayUsToDelayMsForTest(999));
  CheckEquals(2, TTestableMaxAsyncScheduler.DelayUsToDelayMsForTest(1001));
  CheckEquals(2, TTestableTTaskScheduler.DelayUsToDelayMsForTest(1001));
  CheckEquals(2, TTestableRawThreadScheduler.DelayUsToDelayMsForTest(1001));
end;

procedure TTestSchedulerContracts.ZeroWindowCoalesceRequestsPositiveDelayAcrossShippedSchedulers;
  procedure AssertZeroWindowPositiveDelay(const aName: string; const aInner: IEventNexusScheduler);
  const
    cTopicName = 'scheduler.zero-window';
  var
    lBus: ImaxBus;
    lCount: Integer;
    lDone: TEvent;
    lLock: TCriticalSection;
    lProbe: TRecordingScheduler;
    lScheduler: IEventNexusScheduler;
    lValue: Integer;
  begin
    lDone := TEvent.Create(nil, True, False, '');
    lLock := TCriticalSection.Create;
    lProbe := TRecordingScheduler.Create(aInner);
    lScheduler := lProbe;
    lBus := TmaxBus.Create(lScheduler);
    lCount := 0;
    lValue := 0;
    try
      maxBusObj(lBus).EnableCoalesceNamedOf<Integer>(cTopicName,
        function(const aValue: Integer): TmaxString
        begin
          Result := 'same';
        end,
        0);
      maxBusObj(lBus).SubscribeNamedOf<Integer>(cTopicName,
        procedure(const aValue: Integer)
        begin
          lLock.Enter;
          try
            Inc(lCount);
            lValue := aValue;
            lDone.SetEvent;
          finally
            lLock.Leave;
          end;
        end);

      maxBusObj(lBus).PostNamedOf<Integer>(cTopicName, 1);
      maxBusObj(lBus).PostNamedOf<Integer>(cTopicName, 2);

      CheckEquals(1, lProbe.DelayedCallCount, aName + ' should schedule one zero-window delayed flush');
      Check(lProbe.LastDelayUs > 0, aName + ' should request a positive zero-window delay');
      CheckEquals(Integer(wrSignaled), Integer(lDone.WaitFor(2000)), aName + ' zero-window coalesced delivery timed out');
      lLock.Enter;
      try
        CheckEquals(1, lCount, aName + ' should deliver one coalesced value');
        CheckEquals(2, lValue, aName + ' should deliver the latest coalesced value');
      finally
        lLock.Leave;
      end;
    finally
      maxBusObj(lBus).EnableCoalesceNamedOf<Integer>(cTopicName, nil);
      lBus.Clear;
      lDone.Free;
      lLock.Free;
    end;
  end;
begin
  AssertZeroWindowPositiveDelay('maxAsync', TTestableMaxAsyncScheduler.Create);
  AssertZeroWindowPositiveDelay('TTask', TTestableTTaskScheduler.Create);
  AssertZeroWindowPositiveDelay('raw-thread', TTestableRawThreadScheduler.Create);
end;

procedure TTestSchedulerContracts.RawThreadZeroWindowClearKeepsStaleFlushInert;
const
  cTopicName = 'scheduler.zero-window.clear.rawthread';
var
  lBus: ImaxBus;
  lDelivered: TEvent;
  lGate: TGatedRawThreadScheduler;
  lLock: TCriticalSection;
  lProbe: TRecordingScheduler;
  lSubscription: ImaxSubscription;
  lValues: TList<Integer>;

  procedure SubscribeRecorder;
  begin
    lSubscription := maxBusObj(lBus).SubscribeNamedOf<Integer>(cTopicName,
      procedure(const aValue: Integer)
      begin
        lLock.Enter;
        try
          lValues.Add(aValue);
          lDelivered.SetEvent;
        finally
          lLock.Leave;
        end;
      end);
    Check(lSubscription.IsActive);
  end;

  procedure CheckStaleFlush;
  begin
    lGate.ReleaseSlot(0);
    Check(lGate.WaitUntilCompleted(0, 2000), 'Stale raw-thread zero-window callback did not finish after release');
    lLock.Enter;
    try
      CheckEquals(0, lValues.Count, 'Releasing the stale raw-thread callback after Clear must stay inert');
    finally
      lLock.Leave;
    end;
  end;

  procedure CheckFreshFlush;
  begin
    lDelivered.ResetEvent;
    lGate.ReleaseSlot(1);
    Check(lGate.WaitUntilCompleted(1, 2000), 'Fresh raw-thread zero-window callback did not finish after release');
    Check(lDelivered.WaitFor(2000) = wrSignaled, 'Fresh raw-thread callback did not deliver the coalesced value');

    lLock.Enter;
    try
      CheckEquals(1, lValues.Count, 'Fresh raw-thread callback should deliver exactly one coalesced value');
      CheckEquals(4, lValues[0], 'Fresh raw-thread callback should deliver only the new final value');
    finally
      lLock.Leave;
    end;
  end;
begin
  TTestableRawThreadScheduler.ResetCreatedThreadCount;
  lGate := TGatedRawThreadScheduler.Create(2);
  lProbe := TRecordingScheduler.Create(lGate);
  lBus := TmaxBus.Create(lProbe);
  lDelivered := TEvent.Create(nil, True, False, '');
  lLock := TCriticalSection.Create;
  lValues := TList<Integer>.Create;
  try
    maxBusObj(lBus).EnableCoalesceNamedOf<Integer>(cTopicName,
      function(const aValue: Integer): TmaxString
      begin
        Result := 'same';
      end,
      0);
    SubscribeRecorder;

    maxBusObj(lBus).PostNamedOf<Integer>(cTopicName, 1);
    maxBusObj(lBus).PostNamedOf<Integer>(cTopicName, 2);

    CheckEquals(1, lProbe.DelayedCallCount, 'RawThread should schedule one zero-window flush for the first burst');
    Check(lProbe.LastDelayUs > 0, 'RawThread should request a positive delay for zero-window coalescing');
    Check(lGate.WaitUntilStarted(0, 2000), 'Stale raw-thread zero-window callback did not reach the gate');

    lBus.Clear;

    SubscribeRecorder;

    maxBusObj(lBus).PostNamedOf<Integer>(cTopicName, 3);
    maxBusObj(lBus).PostNamedOf<Integer>(cTopicName, 4);

    CheckEquals(2, lProbe.DelayedCallCount, 'RawThread should schedule a fresh zero-window flush after Clear');
    Check(lGate.WaitUntilStarted(1, 2000), 'Fresh raw-thread zero-window callback did not reach the gate');

    CheckStaleFlush;
    CheckFreshFlush;

  finally
    lGate.ReleaseAll;
    maxBusObj(lBus).EnableCoalesceNamedOf<Integer>(cTopicName, nil);
    lBus.Clear;
    lValues.Free;
    lLock.Free;
    lDelivered.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestSchedulerContracts);

end.
