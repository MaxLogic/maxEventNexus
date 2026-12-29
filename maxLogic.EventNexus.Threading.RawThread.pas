unit maxLogic.EventNexus.Threading.RawThread;

interface

uses
  Classes, SysUtils,
  maxLogic.EventNexus.Threading.Adapter;

type
  TmaxRawThreadScheduler = class(TInterfacedObject, IEventNexusScheduler)
  protected
    class function DelayUsToDelayMs(aDelayUs: Integer): Integer; static;
    function ResolveDelayMs(aDelayUs: Integer): Integer; virtual;
    function CreateProcThread(const aProc: TmaxProc; aDelayMs: Integer): TThread; virtual;
    procedure StartProcThread(const aProc: TmaxProc; aDelayUs: Integer);
  public
    procedure RunAsync(const aProc: TmaxProc);
    procedure RunOnMain(const aProc: TmaxProc);
    procedure RunDelayed(const aProc: TmaxProc; aDelayUs: Integer);
    function IsMainThread: Boolean;
  end;

implementation

uses
  maxLogic.EventNexus.Threading.Deadlines;

type
  TmaxProcThread = class(TThread)
  private
    fProc: TmaxProc;
    fDelayMs: Integer;
  protected
    procedure Execute; override;
  public
    constructor Create(const aProc: TmaxProc; aDelayMs: Integer);
  end;

{ TmaxProcThread }

constructor TmaxProcThread.Create(const aProc: TmaxProc; aDelayMs: Integer);
begin
  inherited Create(True);
  FreeOnTerminate := True;
  fProc := aProc;
  if aDelayMs > 0 then
    fDelayMs := aDelayMs
  else
    fDelayMs := 0;
end;

procedure TmaxProcThread.Execute;
var
  lProc: TmaxProc;
begin
  lProc := fProc;
  fProc := nil;
  if fDelayMs > 0 then
    TThread.Sleep(fDelayMs);
  if ProcAssigned(lProc) then
    lProc();
end;

class function TmaxRawThreadScheduler.DelayUsToDelayMs(aDelayUs: Integer): Integer;
begin
  Result := CeilDelayMs(aDelayUs);
end;

{ TmaxRawThreadScheduler }

function TmaxRawThreadScheduler.ResolveDelayMs(aDelayUs: Integer): Integer;
begin
  Result := DelayUsToDelayMs(aDelayUs);
end;

function TmaxRawThreadScheduler.CreateProcThread(const aProc: TmaxProc; aDelayMs: Integer): TThread;
begin
  Result := TmaxProcThread.Create(aProc, aDelayMs);
end;

procedure TmaxRawThreadScheduler.StartProcThread(const aProc: TmaxProc; aDelayUs: Integer);
var
  lDelayMs: Integer;
  lThread: TThread;
begin
  if not ProcAssigned(aProc) then
    Exit;
  lDelayMs := 0;
  if aDelayUs > 0 then
    lDelayMs := ResolveDelayMs(aDelayUs);
  lThread := CreateProcThread(aProc, lDelayMs);
  if lThread = nil then
    raise EInvalidOperation.Create('No worker for scheduled callback');
  lThread.Start;
end;

procedure TmaxRawThreadScheduler.RunAsync(const aProc: TmaxProc);
begin
  try
    StartProcThread(aProc, 0);
  except
    if not OnDeadlineThread then
      raise;
    // The delay was already accepted. Try a plain worker before running inline.
    try
      TmaxProcThread.Create(aProc, 0).Start;
    except
      aProc();
    end;
  end;
end;

procedure TmaxRawThreadScheduler.RunOnMain(const aProc: TmaxProc);
begin
  if not ProcAssigned(aProc) then
    Exit;
  TThread.Queue(nil,
    procedure
    begin
      aProc();
    end);
end;

procedure TmaxRawThreadScheduler.RunDelayed(const aProc: TmaxProc; aDelayUs: Integer);
begin
  if not ProcAssigned(aProc) then
    Exit;
  if aDelayUs <= 0 then
    RunAsync(aProc)
  else
    QueueDeadline(Self, aProc, ResolveDelayMs(aDelayUs));
end;

function TmaxRawThreadScheduler.IsMainThread: Boolean;
begin
  Result := TThread.CurrentThread.ThreadID = MainThreadID;
end;

end.
