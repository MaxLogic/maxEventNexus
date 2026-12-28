unit maxLogic.EventNexus.Cron;

interface

uses
  System.SysUtils,
  maxCron,
  maxLogic.EventNexus.Core;

function CronPost(const aBus: ImaxBus; const aTopic: string): TmaxCronNotifyProc;

implementation

function CronPost(const aBus: ImaxBus; const aTopic: string): TmaxCronNotifyProc;
var
  lBus: ImaxBus;
  lTopic: string;
begin
  if aBus = nil then
    raise EArgumentNilException.Create('aBus');
  lBus := aBus;
  lTopic := aTopic;
  Result :=
    procedure(aEvent: IMaxCronEvent)
    begin
      lBus.PostNamed(lTopic);
    end;
end;

end.
