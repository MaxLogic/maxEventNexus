unit maxLogic.EventNexus.Threading.MaxAsync;

interface

uses
  Classes, SysUtils,
  maxAsync,
  maxLogic.EventNexus.Threading.Adapter;

type
  TMaxAsyncWorkItem = class
  private
    fProc: TmaxProc;
  public
    constructor Create(const aProc: TmaxProc);
    procedure Execute;
  end;

  TmaxAsyncScheduler = class(TInterfacedObject, IEventNexusScheduler)
  private
    fProcessor: TAsyncCollectionProcessor<TMaxAsyncWorkItem>;
    procedure ScheduleAsync(const aProc: TmaxProc; aDelayUs: Integer);
  protected
    class function DelayUsToDelayMs(aDelayUs: Integer): Integer; static;
    procedure EnqueueWork(const aProc: TmaxProc); virtual;
    procedure SubmitDelayedWork(const aProc: TmaxProc; aDelayMs: Integer); virtual;
    procedure RunFallbackAsync(const aProc: TmaxProc; aDelayMs: Integer); virtual;
  public
    constructor Create;
    destructor Destroy; override;
    procedure RunAsync(const aProc: TmaxProc);
    procedure RunOnMain(const aProc: TmaxProc);
    procedure RunDelayed(const aProc: TmaxProc; aDelayUs: Integer);
    function IsMainThread: Boolean;
  end;

function CreateMaxAsyncScheduler: IEventNexusScheduler;

implementation

threadvar
  gWorkerProcessor: TObject;

constructor TMaxAsyncWorkItem.Create(const aProc: TmaxProc);
begin
  inherited Create;
  fProc := aProc;
end;

procedure TMaxAsyncWorkItem.Execute;
var
  lProc: TmaxProc;
begin
  lProc := fProc;
  fProc := nil;
  if ProcAssigned(lProc) then
    lProc();
end;

constructor TmaxAsyncScheduler.Create;
var
  lProcessor: TObject;
  lWorkerCount: Integer;
  lQueueCapacity: Integer;
begin
  inherited Create;
  fProcessor := TAsyncCollectionProcessor<TMaxAsyncWorkItem>.Create;
  lProcessor := fProcessor;
  fProcessor.Proc :=
    procedure(const aItem: TMaxAsyncWorkItem)
    var
      lPrevious: TObject;
    begin
      if aItem = nil then
        Exit;
      lPrevious := gWorkerProcessor;
      gWorkerProcessor := lProcessor;
      try
        try
          aItem.Execute;
        finally
          aItem.Free;
        end;
      finally
        gWorkerProcessor := lPrevious;
      end;
    end;

  lWorkerCount := TThread.ProcessorCount;
  if lWorkerCount < 2 then
    lWorkerCount := 2;
  lQueueCapacity := lWorkerCount * 256;
  if lQueueCapacity < 1024 then
    lQueueCapacity := 1024;

  fProcessor.SimultanousThreadCount := lWorkerCount;
  fProcessor.QueueMode := acpqmLockFreeMpmcRingQueue;
  fProcessor.QueueCapacity := lQueueCapacity;
  fProcessor.BackpressureMode := acpbmBlock;
end;

destructor TmaxAsyncScheduler.Destroy;
begin
  if (fProcessor <> nil) and (gWorkerProcessor = fProcessor) then
    FreeFromAnotherThread(fProcessor)
  else
    fProcessor.Free;
  inherited;
end;

procedure TmaxAsyncScheduler.EnqueueWork(const aProc: TmaxProc);
var
  lItem: TMaxAsyncWorkItem;
begin
  if not ProcAssigned(aProc) then
    Exit;
  lItem := TMaxAsyncWorkItem.Create(aProc);
  try
    fProcessor.Add(lItem);
  except
    lItem.Free;
    raise;
  end;
end;

class function TmaxAsyncScheduler.DelayUsToDelayMs(aDelayUs: Integer): Integer;
begin
  Result := CeilDelayMs(aDelayUs);
end;

procedure TmaxAsyncScheduler.SubmitDelayedWork(const aProc: TmaxProc; aDelayMs: Integer);
var
  lHandle: iAsync; //PALOFF lifetime anchor for async handle until completion callback
  lSelf: IEventNexusScheduler;
begin
  lSelf := Self as IEventNexusScheduler;
  lHandle := SimpleAsyncCall(
    procedure
    begin
      if aDelayMs > 0 then
        TThread.Sleep(aDelayMs);
      lSelf.RunAsync(aProc);
    end,
    '',
    procedure
    begin
      lHandle := nil;
    end);
end;

procedure TmaxAsyncScheduler.RunFallbackAsync(const aProc: TmaxProc; aDelayMs: Integer);
var
  lDelayMsCopy: Integer;
  lProcCopy: TmaxProc;
  lThread: TThread;
begin
  if not ProcAssigned(aProc) then
    Exit;
  lDelayMsCopy := aDelayMs;
  lProcCopy := aProc;
  try
    lThread := TThread.CreateAnonymousThread(
      procedure
      begin
        if lDelayMsCopy > 0 then
          TThread.Sleep(lDelayMsCopy);
        if ProcAssigned(lProcCopy) then
          lProcCopy();
      end);
    lThread.FreeOnTerminate := True;
    lThread.Start;
  except
    if lDelayMsCopy > 0 then
      TThread.Sleep(lDelayMsCopy);
    aProc();
  end;
end;

procedure TmaxAsyncScheduler.ScheduleAsync(const aProc: TmaxProc; aDelayUs: Integer);
var
  lDelayMs: Integer;
  lProc: TmaxProc;
begin
  if not ProcAssigned(aProc) then
    Exit;
  lProc := aProc;
  if aDelayUs <= 0 then
  begin
    try
      EnqueueWork(lProc);
    except
      RunFallbackAsync(lProc, 0);
    end;
    Exit;
  end;

  lDelayMs := DelayUsToDelayMs(aDelayUs);
  try
    SubmitDelayedWork(lProc, lDelayMs);
  except
    // Keep async semantics even if the maxAsync backend rejects submission.
    RunFallbackAsync(lProc, lDelayMs);
  end;
end;

procedure TmaxAsyncScheduler.RunAsync(const aProc: TmaxProc);
begin
  ScheduleAsync(aProc, 0);
end;

procedure TmaxAsyncScheduler.RunDelayed(const aProc: TmaxProc; aDelayUs: Integer);
begin
  ScheduleAsync(aProc, aDelayUs);
end;

procedure TmaxAsyncScheduler.RunOnMain(const aProc: TmaxProc);
begin
  if not ProcAssigned(aProc) then
    Exit;
  if IsMainThread() then
    aProc()
  else
    TThread.Queue(nil,
      procedure
      begin
        aProc();
      end);
end;

function TmaxAsyncScheduler.IsMainThread: Boolean;
begin
  Result := TThread.CurrentThread.ThreadID = MainThreadID;
end;

function CreateMaxAsyncScheduler: IEventNexusScheduler;
begin
  Result := TmaxAsyncScheduler.Create;
end;

end.
