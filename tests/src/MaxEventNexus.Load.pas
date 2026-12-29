unit MaxEventNexus.Load;

interface

function RunDeadlineProbe: Integer;
function RunSustained: Integer;

implementation

uses
  System.Classes, System.Diagnostics, System.IOUtils, System.SyncObjs, System.SysUtils,
  {$IFDEF MSWINDOWS}
  Winapi.PsAPI, Winapi.TlHelp32, Winapi.Windows,
  {$ENDIF}
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, MaxEventNexus.Testing,
  maxLogic.EventNexus.Threading.Adapter, maxLogic.EventNexus.Threading.MaxAsync,
  maxLogic.EventNexus.Threading.RawThread, maxLogic.EventNexus.Threading.TTask;

function ProcessThreads: Integer;
{$IFDEF MSWINDOWS}
var
  lEntry: TThreadEntry32;
  lSnapshot: THandle;
begin
  Result := 0;
  lSnapshot := CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
  if lSnapshot = INVALID_HANDLE_VALUE then
    RaiseLastOSError;
  try
    lEntry.dwSize := SizeOf(lEntry);
    if not Thread32First(lSnapshot, lEntry) then
      RaiseLastOSError;
    repeat
      if lEntry.th32OwnerProcessID = GetCurrentProcessId then
        Inc(Result);
    until not Thread32Next(lSnapshot, lEntry);
  finally
    CloseHandle(lSnapshot);
  end;
end;
{$ELSE}
begin
  Result := Length(TDirectory.GetDirectories('/proc/self/task'));
end;
{$ENDIF}

function ProbeDeadlines(const aName: string; const aScheduler: IEventNexusScheduler): Boolean;
const
  cCount = 2000;
  cDelayMs = 1500;
var
  lBefore, lPending, lCount, lFinished, lEarly: Integer;
  lWatch: TStopwatch;
  lProbeMs: Int64;
  lSubmitMs: Int64;
  lNearMs, lAsyncMs: Integer;
begin
  lBefore := ProcessThreads;
  lFinished := 0;
  lEarly := 0;
  lCount := 0;
  lNearMs := -1;
  lAsyncMs := -1;
  lWatch := TStopwatch.StartNew;
  while lCount < cCount do
  begin
    aScheduler.RunDelayed(
      procedure
      begin
        if lWatch.ElapsedMilliseconds < cDelayMs then
          TInterlocked.Increment(lEarly);
        TInterlocked.Increment(lFinished);
      end, cDelayMs * 1000);
    Inc(lCount);
    // Stop a thread-per-delay backend before exhausting Win32 address space.
    if (lCount = 128) and (ProcessThreads - lBefore > 96) then
      Break;
  end;
  lSubmitMs := lWatch.ElapsedMilliseconds;
  lPending := ProcessThreads;
  lProbeMs := lWatch.ElapsedMilliseconds;
  aScheduler.RunAsync(
    procedure
    begin
      TInterlocked.Exchange(lAsyncMs, Integer(lWatch.ElapsedMilliseconds));
    end);
  aScheduler.RunDelayed(
    procedure
    begin
      TInterlocked.Exchange(lNearMs, Integer(lWatch.ElapsedMilliseconds));
    end, 20000);
  while (lWatch.ElapsedMilliseconds < 90000) and
    ((TInterlocked.CompareExchange(lFinished, 0, 0) < lCount) or
     (TInterlocked.CompareExchange(lNearMs, 0, 0) < 0) or (TInterlocked.CompareExchange(lAsyncMs, 0, 0) < 0)) do
    TThread.Sleep(1);
  Writeln(aName, ' submitted=', lCount, ' submit_ms=', lSubmitMs, ' pending_threads_delta=', lPending - lBefore,
    ' async_ms=', lAsyncMs - lProbeMs, ' near_ms=', lNearMs - lProbeMs, ' finished=', lFinished, ' early=', lEarly);
  Flush(Output);
  Result := (lCount = cCount) and (lFinished = cCount) and (lEarly = 0) and
    (lAsyncMs >= lProbeMs) and (lAsyncMs < cDelayMs) and (lNearMs >= lProbeMs + 19) and (lNearMs < cDelayMs);
end;

function RunDeadlineProbe: Integer;
begin
  Result := 0;
  if not ProbeDeadlines('RawThread', TmaxRawThreadScheduler.Create) then
    Result := 1;
  if not ProbeDeadlines('maxAsync', CreateMaxAsyncScheduler) then
    Result := 1;
  if not ProbeDeadlines('TTask', CreateTTaskScheduler) then
    Result := 1;
end;

const
  cRounds = 10;
  cWriters = 4;
  cWrites = 50000;
  cCapacity = 64;
  cChurn = 1000;

type
  TLoadRound = class
  private
    fBus: ImaxBus;
    fReady: Integer;
    fHits: TArray<Integer>;
    fLate, fObserved: Integer;
    procedure Cycle;
    function Worker(aIndex: Integer): TThread;
    procedure Produce(aIndex: Integer);
    procedure RunWriters;
    procedure CheckMailbox;
  public
    procedure Run;
  end;

function ResidentKiB: Int64;
{$IFDEF MSWINDOWS}
var
  lCounters: TProcessMemoryCounters;
begin
  lCounters.cb := SizeOf(lCounters);
  if not GetProcessMemoryInfo(GetCurrentProcess, @lCounters, SizeOf(lCounters)) then
    RaiseLastOSError;
  Result := lCounters.WorkingSetSize div 1024;
end;
{$ELSE}
var
  lStatus: TextFile;
  lLine: string;
begin
  AssignFile(lStatus, '/proc/self/status');
  Reset(lStatus);
  try
    while not Eof(lStatus) do
    begin
      Readln(lStatus, lLine);
      if lLine.StartsWith('VmRSS:') then
        Exit(StrToInt64(Trim(Copy(lLine, 7, Length(lLine) - 8))));
    end;
    raise Exception.Create('No VmRSS in /proc/self/status');
  finally
    CloseFile(lStatus);
  end;
end;
{$ENDIF}

procedure TLoadRound.Cycle;
var
  lClosed, lBefore: Integer;
  lWatch: TStopwatch;
  lSub: ImaxSubscription;
begin
  // Each callback captures its own retirement flag, even if a snapshot outlives this call.
  lClosed := 0;
  lBefore := TInterlocked.CompareExchange(fObserved, 0, 0);
  lSub := maxBusObj(fBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      if TInterlocked.CompareExchange(lClosed, 0, 0) <> 0 then
        TInterlocked.Increment(fLate);
      TInterlocked.Increment(fObserved);
    end);
  TInterlocked.Increment(fReady);
  lWatch := TStopwatch.StartNew;
  while TInterlocked.CompareExchange(fObserved, 0, 0) = lBefore do
  begin
    if lWatch.ElapsedMilliseconds > 10000 then
      raise Exception.Create('No overlap between publishers and subscription changes');
    TThread.Yield;
  end;
  if not lSub.WaitAndUnsubscribe(10000) then
    raise Exception.Create('Subscriber did not drain');
  TInterlocked.Exchange(lClosed, 1);
end;

procedure TLoadRound.Produce(aIndex: Integer);
var
  i, j: Integer;
  lBus: TmaxBus;
  lWatch: TStopwatch;
begin
  if aIndex = cWriters then
  begin
    for i := 1 to cChurn do
      Cycle;
  end else begin
    lBus := maxBusObj(fBus);
    // Reserve a batch for each transient receiver. Publishers may lag behind each other.
    for i := 1 to cChurn do
    begin
      lWatch := TStopwatch.StartNew;
      while TInterlocked.CompareExchange(fReady, 0, 0) < i do
      begin
        if lWatch.ElapsedMilliseconds > 10000 then
          raise Exception.Create('Subscription did not start');
        TThread.Yield;
      end;
      for j := (i - 1) * cWrites div cChurn to i * cWrites div cChurn - 1 do
        lBus.Post<Integer>(aIndex * cWrites + j);
    end;
  end;
end;

function TLoadRound.Worker(aIndex: Integer): TThread;
begin
  Result := NewTestWorker(procedure begin Produce(aIndex); end);
end;

procedure TLoadRound.RunWriters;
var
  lThreads: TArray<TThread>;
  lThread: TThread;
  i: Integer;
begin
  SetLength(lThreads, cWriters + 1);
  try
    for i := 0 to High(lThreads) do
    begin
      lThreads[i] := Worker(i);
      lThreads[i].Start;
    end;
    for lThread in lThreads do
      lThread.WaitFor;
    for lThread in lThreads do
      if lThread.FatalException <> nil then
        raise Exception.Create('Producer failed: ' + Exception(lThread.FatalException).Message);
  finally
    for lThread in lThreads do
      lThread.Free;
  end;
end;

procedure TLoadRound.CheckMailbox;
var
  lMailbox: ImaxMailbox;
  lPolicy: TmaxMailboxPolicy;
  lSub: ImaxSubscription;
  lDropped, i: Integer;
begin
  lPolicy := Default(TmaxMailboxPolicy);
  lPolicy.MaxDepth := cCapacity;
  lPolicy.Overflow := MailboxDropNewest;
  lMailbox := TmaxMailbox.Create(lPolicy);
  lSub := maxBusObj(fBus).SubscribeNamedIn('saturated', lMailbox,
    procedure begin Inc(fLate); end);
  lDropped := 0;
  for i := 1 to cCapacity * 4 do
    if not fBus.TryPostNamed('saturated') then
      Inc(lDropped);
  if (lDropped <> 3 * cCapacity) or (lMailbox.PendingCount <> cCapacity) then
    raise Exception.Create('Mailbox admission mismatch');
  if not lSub.WaitAndUnsubscribe(0) then
    raise Exception.Create('Queued callbacks incorrectly counted as active');
  lMailbox.PumpAll;
  if lMailbox.PendingCount <> 0 then
    raise Exception.Create('Mailbox did not drain');

  lSub := maxBusObj(fBus).SubscribeNamedIn('teardown', lMailbox,
    procedure begin Inc(fLate); end);
  if not fBus.TryPostNamed('teardown') or (lMailbox.PendingCount <> 1) then
    raise Exception.Create('Missing live item before teardown');
  fBus := nil;
  lMailbox.PumpAll;
  if lSub.IsActive or (lMailbox.PendingCount <> 0) then
    raise Exception.Create('Mailbox receiver outlived the bus');
end;

procedure TLoadRound.Run;
var
  lSub: ImaxSubscription;
  lPolicy: TmaxQueuePolicy;
  i: Integer;
begin
  fBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lPolicy := Default(TmaxQueuePolicy);
  lPolicy.MaxDepth := 256;
  lPolicy.Overflow := Block;
  maxBusObj(fBus).SetPolicyFor<Integer>(lPolicy);
  SetLength(fHits, cWriters * cWrites);
  lSub := maxBusObj(fBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      if (aValue < 0) or (aValue >= Length(fHits)) then
        raise Exception.Create('Unexpected event ID');
      TInterlocked.Increment(fHits[aValue]);
    end);
  RunWriters;
  if not lSub.WaitAndUnsubscribe(10000) then
    raise Exception.Create('Permanent subscriber did not drain');
  for i := 0 to High(fHits) do
    if fHits[i] <> 1 then
      raise Exception.CreateFmt('Event %d delivered %d times', [i, fHits[i]]);
  CheckMailbox;
  if fLate <> 0 then
    raise Exception.CreateFmt('%d callbacks after shutdown', [fLate]);
  Write(' active_cycles=', cChurn, ' observed_during_churn=', fObserved);
end;

procedure SampleResources;
begin
  Writeln(' rss_kib=', ResidentKiB, ' threads=', ProcessThreads);
  Flush(Output);
end;

function RunSustained: Integer;
var
  i: Integer;
  lRound: TLoadRound;
begin
  Write('round=0');
  SampleResources;
  for i := 1 to cRounds do
  begin
    Write('round=', i);
    lRound := TLoadRound.Create;
    try
      lRound.Run;
    finally
      lRound.Free;
    end;
    SampleResources;
  end;
  Writeln('SUSTAINED PASS posts=', cRounds * cWriters * cWrites, ' drains=', cRounds * cChurn,
    ' mailbox_drops=', cRounds * cCapacity * 3, ' late=0');
  Result := 0;
end;

end.
