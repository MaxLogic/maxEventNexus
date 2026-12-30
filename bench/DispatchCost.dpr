program DispatchCost;

{$APPTYPE CONSOLE}

uses
  System.Classes, System.Diagnostics, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  Winapi.Windows,
  iPub.Rtl.Messaging, NX.Horizon,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Threading.Adapter, maxLogic.EventNexus.Threading.MaxAsync,
  maxLogic.EventNexus.Threading.TTask;

type
  IBenchEvent = interface
    ['{54A9A7A4-8D5B-4BE6-8FDE-1F7A58A5CE2E}']
    function GetId: Integer;
    function GetPostedAt: Int64;
  end;

  TBenchEvent = class(TInterfacedObject, IBenchEvent)
  private
    fId: Integer;
    fPostedAt: Int64;
  public
    constructor Create(aId: Integer);
    function GetId: Integer;
    function GetPostedAt: Int64;
  end;

  TReceiver = class
  private
    fSum: Int64;
    fWork: Integer;
  public
    procedure Count(const aEvent: IBenchEvent);
    procedure CountAndTime(const aEvent: IBenchEvent);
  end;

  TPostEvent = reference to procedure(const aEvent: IBenchEvent);

  TOptions = record
    Asynchronous: Boolean;
    Framework: string;
    Subscribers, Events, GapUs, WorkUs, Runs: Integer;
    procedure Parse;
  end;

  TBench = class
  private
    fDone: TEvent;
    fKeep: TArray<IInterface>;
    fLatency: TArray<Int64>;
    fOptions: TOptions;
    fPending, fUnrecorded, fWorkLoops: Integer;
    fPost: TPostEvent;
    fReceivers: TArray<TReceiver>;
    procedure CheckSum(aExpected: Int64);
    procedure Connect;
    procedure ConnectEventNexus;
    procedure ConnectHorizon;
    procedure ConnectIPub;
    function MeasureAsync(out aPostUs, aP50, aP95, aP99: Double): Double;
    function MeasureSync(aAllocate: Boolean): Double;
    procedure RunAsync;
    procedure RunSync;
    procedure WaitUntil(aTimestamp: Int64);
  public
    constructor Create(const aOptions: TOptions);
    destructor Destroy; override;
    procedure Run;
  end;

var
  gBench: TBench;

function Burn(aLoops: Integer): Cardinal;
var
  i: Integer;
begin
  Result := 1;
  for i := 1 to aLoops do
    Result := Result * 1664525 + 1013904223;
end;

// The shortest of several runs is the one that nothing interrupted.
function LoopsFor(aWorkUs: Integer): Integer;
const
  cSample = 1000000;
var
  i: Integer;
  lBest: Int64;
  lUsed: Cardinal;
  lWatch: TStopwatch;
begin
  lBest := High(Int64);
  lUsed := 0;
  for i := 1 to 20 do
  begin
    lWatch := TStopwatch.StartNew;
    lUsed := lUsed xor Burn(cSample);
    if lWatch.ElapsedTicks < lBest then
      lBest := lWatch.ElapsedTicks;
  end;
  Result := Round(Int64(aWorkUs) * TStopwatch.Frequency / 1e6 * cSample / lBest);
  // Keeps the compiler from dropping the measured work.
  if lUsed = 1 then
    Inc(Result);
end;

constructor TBenchEvent.Create(aId: Integer);
begin
  inherited Create;
  fId := aId;
  fPostedAt := TStopwatch.GetTimeStamp;
end;

function TBenchEvent.GetId: Integer;
begin
  Result := fId;
end;

function TBenchEvent.GetPostedAt: Int64;
begin
  Result := fPostedAt;
end;

procedure TReceiver.Count(const aEvent: IBenchEvent);
begin
  Inc(fSum, aEvent.GetId);
end;

// The other frameworks can run one receiver on several threads at once.
procedure TReceiver.CountAndTime(const aEvent: IBenchEvent);
var
  lIndex: Integer;
  lNow: Int64;
begin
  lNow := TStopwatch.GetTimeStamp;
  TInterlocked.Add(fSum, aEvent.GetId);
  lIndex := TInterlocked.Decrement(gBench.fPending);
  if lIndex >= 0 then
    gBench.fLatency[lIndex] := lNow - aEvent.GetPostedAt;
  if gBench.fWorkLoops <> 0 then
    TInterlocked.Exchange(fWork, Integer(Burn(gBench.fWorkLoops)));
  // Another callback may still be storing its sample, so count the finished ones separately.
  if TInterlocked.Decrement(gBench.fUnrecorded) = 0 then
    gBench.fDone.SetEvent;
end;

procedure TOptions.Parse;
var
  i: Integer;
  lName, lValue: string;
  lParts: TArray<string>;
begin
  Asynchronous := False;
  Framework := 'weak';
  Subscribers := 1;
  Events := 2000;
  GapUs := 0;
  WorkUs := 0;
  Runs := 21;
  for i := 1 to ParamCount do
  begin
    lParts := ParamStr(i).Split(['=']);
    if Length(lParts) <> 2 then
      raise EArgumentException.Create('Expected --name=value: ' + ParamStr(i));
    lName := LowerCase(lParts[0]);
    lValue := LowerCase(lParts[1]);
    if (lName = '--delivery') and ((lValue = 'async') or (lValue = 'posting')) then
      Asynchronous := lValue = 'async'
    else if lName = '--framework' then
      Framework := lValue
    else if lName = '--subscribers' then
      Subscribers := StrToInt(lValue)
    else if lName = '--events' then
      Events := StrToInt(lValue)
    else if lName = '--gap' then
      GapUs := StrToInt(lValue)
    else if lName = '--work' then
      WorkUs := StrToInt(lValue)
    else if lName = '--runs' then
      Runs := StrToInt(lValue)
    else
      raise EArgumentException.Create('Unknown option: ' + ParamStr(i));
  end;
  if (Subscribers < 1) or (Events < 1) or (GapUs < 0) or (WorkUs < 0) or (Runs < 1) then
    raise EArgumentException.Create('Counts must be positive');
  if (Framework = 'parallel') and not Asynchronous then
    raise EArgumentException.Create('The parallel framework needs --delivery=async');
end;

constructor TBench.Create(const aOptions: TOptions);
var
  i: Integer;
begin
  inherited Create;
  fOptions := aOptions;
  fDone := TEvent.Create(nil, True, False, '');
  SetLength(fReceivers, aOptions.Subscribers);
  for i := 0 to High(fReceivers) do
    fReceivers[i] := TReceiver.Create;
end;

destructor TBench.Destroy;
var
  lReceiver: TReceiver;
begin
  fPost := nil;
  fKeep := nil;
  for lReceiver in fReceivers do
    lReceiver.Free;
  fDone.Free;
  inherited;
end;

procedure TBench.CheckSum(aExpected: Int64);
var
  lReceiver: TReceiver;
begin
  for lReceiver in fReceivers do
  begin
    if TInterlocked.Read(lReceiver.fSum) <> aExpected then
      raise EInvalidOpException.CreateFmt('A receiver saw %d instead of %d', [lReceiver.fSum, aExpected]);
    lReceiver.fSum := 0;
  end;
end;

procedure TBench.ConnectIPub;
var
  lManager: TipMessaging;
  lReceiver: TReceiver;
begin
  lManager := TipMessaging.NewManager;
  for lReceiver in fReceivers do
    if fOptions.Asynchronous then
      lManager.SubscribeMethod<IBenchEvent>('', lReceiver.CountAndTime, TipMessagingThread.Async)
    else
      lManager.SubscribeMethod<IBenchEvent>('', lReceiver.Count, TipMessagingThread.Posting);
  fPost :=
    procedure(const aEvent: IBenchEvent)
    begin
      lManager.Post<IBenchEvent>(aEvent);
    end;
end;

procedure TBench.ConnectHorizon;
var
  lHorizon: TNxHorizon;
  lReceiver: TReceiver;
begin
  lHorizon := TNxHorizon.Create;
  for lReceiver in fReceivers do
    if fOptions.Asynchronous then
      fKeep := fKeep + [IInterface(lHorizon.Subscribe<IBenchEvent>(TNxHorizonDelivery.Async, lReceiver.CountAndTime))]
    else
      fKeep := fKeep + [IInterface(lHorizon.Subscribe<IBenchEvent>(TNxHorizonDelivery.Sync, lReceiver.Count))];
  fPost :=
    procedure(const aEvent: IBenchEvent)
    begin
      lHorizon.Post<IBenchEvent>(aEvent);
    end;
end;

procedure TBench.ConnectEventNexus;
var
  lBus: TmaxBus;
  lDelivery: TmaxDelivery;
  lHandler: TmaxObjProcOf<IBenchEvent>;
  lOwner: ImaxBus;
  lReceiver: TReceiver;
  lScheduler: IEventNexusScheduler;
begin
  if fOptions.Framework = 'maxasync' then
    lScheduler := CreateMaxAsyncScheduler
  else if (fOptions.Framework = 'weak') or (fOptions.Framework = 'strong') or (fOptions.Framework = 'parallel') then
    lScheduler := CreateTTaskScheduler
  else
    raise EArgumentException.Create('Unknown framework ' + fOptions.Framework);
  lBus := TmaxBus.Create(lScheduler);
  lOwner := lBus;
  fKeep := [lOwner];
  for lReceiver in fReceivers do
  begin
    lDelivery := TmaxDelivery.Posting;
    lHandler := lReceiver.Count;
    if fOptions.Asynchronous then
    begin
      lDelivery := TmaxDelivery.Async;
      if fOptions.Framework = 'parallel' then
        lDelivery := TmaxDelivery.Parallel;
      lHandler := lReceiver.CountAndTime;
    end;
    if fOptions.Framework = 'strong' then
      fKeep := fKeep + [IInterface(lBus.SubscribeGuidOfStrong<IBenchEvent>(lHandler, lDelivery))]
    else
      fKeep := fKeep + [IInterface(lBus.SubscribeGuidOf<IBenchEvent>(lHandler, lDelivery))];
  end;
  fPost :=
    procedure(const aEvent: IBenchEvent)
    begin
      lBus.PostGuidOf<IBenchEvent>(aEvent);
    end;
end;

procedure TBench.Connect;
begin
  if fOptions.Framework = 'ipub' then
    ConnectIPub
  else if fOptions.Framework = 'horizon' then
    ConnectHorizon
  else
    ConnectEventNexus;
end;

procedure TBench.WaitUntil(aTimestamp: Int64);
begin
  while TStopwatch.GetTimeStamp < aTimestamp do
    YieldProcessor;
end;

function Median(var aValues: TArray<Double>): Double;
begin
  TArray.Sort<Double>(aValues);
  Result := aValues[Length(aValues) div 2];
end;

function PercentileUs(const aSorted: TArray<Int64>; aPercent: Integer): Double;
begin
  Result := aSorted[(Length(aSorted) * aPercent + 99) div 100 - 1] * 1e6 / TStopwatch.Frequency;
end;

function TBench.MeasureSync(aAllocate: Boolean): Double;
var
  i: Integer;
  lEvent: IBenchEvent;
  lWatch: TStopwatch;
begin
  lEvent := TBenchEvent.Create(1);
  lWatch := TStopwatch.StartNew;
  if aAllocate then
  begin
    for i := 1 to fOptions.Events do
    begin
      lEvent := TBenchEvent.Create(1);
      fPost(lEvent);
    end;
  end else begin
    for i := 1 to fOptions.Events do
      fPost(lEvent);
  end;
  Result := lWatch.ElapsedTicks * 1e9 / TStopwatch.Frequency / fOptions.Events;
  CheckSum(fOptions.Events);
end;

procedure TBench.RunSync;
var
  i: Integer;
  lAllocated, lReused: TArray<Double>;
begin
  // The first pass only warms the caches.
  for i := 0 to fOptions.Runs do
  begin
    lReused := lReused + [MeasureSync(False)];
    lAllocated := lAllocated + [MeasureSync(True)];
  end;
  Delete(lReused, 0, 1);
  Delete(lAllocated, 0, 1);
  Writeln('platform,framework,subscribers,events,dispatch_ns,dispatch_and_allocate_ns');
  Writeln(Format('Win%d,%s,%d,%d,%.1f,%.1f', [SizeOf(Pointer) * 8, fOptions.Framework, fOptions.Subscribers,
    fOptions.Events, Median(lReused), Median(lAllocated)], TFormatSettings.Invariant));
end;

function TBench.MeasureAsync(out aPostUs, aP50, aP95, aP99: Double): Double;
const
  cTimeoutMs = 60000;
var
  i: Integer;
  lEvent: IBenchEvent;
  lGapTicks, lNext: Int64;
  lWatch: TStopwatch;
begin
  fDone.ResetEvent;
  fPending := fOptions.Events * fOptions.Subscribers;
  fUnrecorded := fPending;
  SetLength(fLatency, fPending);
  lGapTicks := fOptions.GapUs * TStopwatch.Frequency div 1000000;
  lWatch := TStopwatch.StartNew;
  lNext := TStopwatch.GetTimeStamp;
  for i := 1 to fOptions.Events do
  begin
    // A late publisher catches up, so every framework gets the same offered load.
    if lGapTicks > 0 then
    begin
      Inc(lNext, lGapTicks);
      WaitUntil(lNext);
    end;
    lEvent := TBenchEvent.Create(i);
    fPost(lEvent);
  end;
  aPostUs := lWatch.ElapsedTicks * 1e6 / TStopwatch.Frequency;
  if fDone.WaitFor(cTimeoutMs) <> wrSignaled then
    raise EInvalidOpException.CreateFmt('Timed out with %d deliveries missing', [fPending]);
  Result := lWatch.ElapsedTicks * 1e6 / TStopwatch.Frequency;
  CheckSum(Int64(fOptions.Events) * (fOptions.Events + 1) div 2);
  TArray.Sort<Int64>(fLatency);
  aP50 := PercentileUs(fLatency, 50);
  aP95 := PercentileUs(fLatency, 95);
  aP99 := PercentileUs(fLatency, 99);
end;

procedure TBench.RunAsync;
var
  i: Integer;
  lBatch, lP50, lP95, lP99, lPost: TArray<Double>;
begin
  SetLength(lBatch, fOptions.Runs + 1);
  SetLength(lP50, fOptions.Runs + 1);
  SetLength(lP95, fOptions.Runs + 1);
  SetLength(lP99, fOptions.Runs + 1);
  SetLength(lPost, fOptions.Runs + 1);
  for i := 0 to fOptions.Runs do
  begin
    lBatch[i] := MeasureAsync(lPost[i], lP50[i], lP95[i], lP99[i]);
    // Let the workers go idle, so every batch starts the same way.
    TThread.Sleep(5);
  end;
  // The first batch includes pool startup.
  Delete(lBatch, 0, 1);
  Delete(lP50, 0, 1);
  Delete(lP95, 0, 1);
  Delete(lP99, 0, 1);
  Delete(lPost, 0, 1);
  Writeln('platform,framework,subscribers,events,gap_us,work_us,batch_us,post_us,p50_us,p95_us,p99_us');
  Writeln(Format('Win%d,%s,%d,%d,%d,%d,%.1f,%.1f,%.1f,%.1f,%.1f', [SizeOf(Pointer) * 8, fOptions.Framework,
    fOptions.Subscribers, fOptions.Events, fOptions.GapUs, fOptions.WorkUs, Median(lBatch), Median(lPost), Median(lP50), Median(lP95),
    Median(lP99)], TFormatSettings.Invariant));
end;

procedure TBench.Run;
begin
  if fOptions.WorkUs <> 0 then
    fWorkLoops := LoopsFor(fOptions.WorkUs);
  Connect;
  if fOptions.Asynchronous then
    RunAsync
  else
    RunSync;
end;

procedure Main;
var
  lOptions: TOptions;
begin
  lOptions.Parse;
  gBench := TBench.Create(lOptions);
  try
    gBench.Run;
  finally
    gBench.Free;
  end;
end;

begin
  try
    Main;
  except
    on e: Exception do
    begin
      Writeln(ErrOutput, e.ClassName, ': ', e.Message);
      ExitCode := 1;
    end;
  end;
end.
