unit maxLogic.EventNexus.Threading.Deadlines;

interface

uses
  maxLogic.EventNexus.Threading.Adapter;

function OnDeadlineThread: Boolean;

procedure QueueDeadline(const aScheduler: IEventNexusScheduler; const aWork: TmaxProc; aDelayMs: Integer);

implementation

uses
  System.Classes, System.Diagnostics, System.Generics.Collections, System.SysUtils;

type
  TDeadline = record
    Due: Int64;
    Scheduler: IEventNexusScheduler;
    Work: TmaxProc;
  end;

  TDeadlineThread = class(TThread)
  private
    function Next(out aItem: TDeadline): Boolean;
  protected
    procedure Execute; override;
  end;

var
  gHeap: TList<TDeadline>;
  gThread: TDeadlineThread;
  gClosing: Boolean;

threadvar
  gOnDeadlineThread: Boolean;

function OnDeadlineThread: Boolean;
begin
  Result := gOnDeadlineThread;
end;

procedure Push(const aItem: TDeadline);
var
  i, j: Integer;
begin
  i := gHeap.Add(aItem);
  while i > 0 do
  begin
    j := (i - 1) div 2;
    if gHeap[j].Due <= aItem.Due then
      Break;
    gHeap.Exchange(i, j);
    i := j;
  end;
  if i = 0 then
    TMonitor.Pulse(gHeap);
end;

procedure Pop(out aItem: TDeadline);
var
  i, j: Integer;
begin
  aItem := gHeap[0];
  gHeap.Exchange(0, gHeap.Count - 1);
  gHeap.Delete(gHeap.Count - 1);
  i := 0;
  while i < gHeap.Count div 2 do
  begin
    j := 2 * i + 1;
    if (j + 1 < gHeap.Count) and (gHeap[j + 1].Due < gHeap[j].Due) then
      Inc(j);
    if gHeap[i].Due <= gHeap[j].Due then
      Break;
    gHeap.Exchange(i, j);
    i := j;
  end;
end;

function TDeadlineThread.Next(out aItem: TDeadline): Boolean;
var
  lTicks, lWaitMs: Int64;
begin
  TMonitor.Enter(gHeap);
  try
    while not gClosing do
    begin
      if gHeap.Count = 0 then
        TMonitor.Wait(gHeap, High(Cardinal))
      else
      begin
        lTicks := gHeap[0].Due - TStopwatch.GetTimeStamp;
        if lTicks <= 0 then
        begin
          Pop(aItem);
          Exit(True);
        end;
        lWaitMs := (lTicks * 1000 + TStopwatch.Frequency - 1) div TStopwatch.Frequency;
        TMonitor.Wait(gHeap, Cardinal(lWaitMs));
      end;
    end;
    Result := False;
  finally
    TMonitor.Exit(gHeap);
  end;
end;

// Keep the backend alive until its worker has run the callback. A final pool
// release on the timer thread could otherwise wait for unrelated workers.
function RetainedWork(aScheduler: IEventNexusScheduler; aWork: TmaxProc): TmaxProc;
begin
  Result :=
    procedure
    begin
      try
        aWork();
      finally
        // Drop the captures while the pool still identifies this worker.
        // Delphi can keep the wrapper itself alive until the next deadline.
        aWork := nil;
        aScheduler := nil;
      end;
    end;
end;

procedure TDeadlineThread.Execute;
var
  lItem: TDeadline;
begin
  gOnDeadlineThread := True;
  while Next(lItem) do
  begin
    try
      lItem.Scheduler.RunAsync(RetainedWork(lItem.Scheduler, lItem.Work));
    except
      // An inline backend fallback may have already invoked the callback.
      // Never replay it or let a user exception terminate the shared timer.
    end;
    lItem := Default(TDeadline);
  end;
end;

procedure QueueDeadline(const aScheduler: IEventNexusScheduler; const aWork: TmaxProc; aDelayMs: Integer);
var
  lItem: TDeadline;
  lThread: TDeadlineThread;
begin
  lItem.Due := TStopwatch.GetTimeStamp + (Int64(aDelayMs) * TStopwatch.Frequency + 999) div 1000;
  lItem.Scheduler := aScheduler;
  lItem.Work := aWork;
  TMonitor.Enter(gHeap);
  try
    if gClosing then
      raise EInvalidOperation.Create('Deadline queue is shutting down');
    if gThread = nil then
    begin
      lThread := TDeadlineThread.Create(True);
      try
        lThread.Start;
        gThread := lThread;
      except
        lThread.Free;
        raise;
      end;
    end;
    Push(lItem);
  finally
    TMonitor.Exit(gHeap);
  end;
end;

procedure StopDeadlines;
begin
  TMonitor.Enter(gHeap);
  try
    gClosing := True;
    TMonitor.Pulse(gHeap);
  finally
    TMonitor.Exit(gHeap);
  end;
  gThread.Free;
  gHeap.Free;
end;

initialization
  gHeap := TList<TDeadline>.Create;
finalization
  StopDeadlines;
end.
