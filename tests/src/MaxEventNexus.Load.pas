unit MaxEventNexus.Load;

interface

function RunDeadlineProbe: Integer;

implementation

uses
  System.Classes, System.Diagnostics, System.IOUtils, System.SyncObjs, System.SysUtils,
  {$IFDEF MSWINDOWS}
  Winapi.TlHelp32, Winapi.Windows,
  {$ENDIF}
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

end.
