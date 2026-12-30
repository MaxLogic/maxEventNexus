unit LateReceiver;

interface

type
  TReceiver = class
  public
    class var Hits: Integer;
    procedure Receive(const aValue: Integer);
    procedure FreeInstance; override;
  end;

var
  LateTarget: TReceiver;

implementation

var
  gReleased: Boolean;

procedure TReceiver.Receive(const aValue: Integer);
begin
  Inc(Hits, aValue);
end;

procedure TReceiver.FreeInstance;
begin
  gReleased := True;
  inherited;
end;

initialization
  LateTarget := TReceiver.Create;

finalization
  if LateTarget <> nil then
  begin
    gReleased := False;
    LateTarget.Free;
    if gReleased then
      Writeln('PASS weak receiver after bus shutdown')
    else
    begin
      Writeln('FAIL missing FreeInstance after bus shutdown');
      ExitCode := 1;
    end;
  end;

end.
