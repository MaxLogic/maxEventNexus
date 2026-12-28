program CronSample;

{$APPTYPE CONSOLE}

uses
  System.SyncObjs, System.SysUtils,
  maxCron,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Cron, maxLogic.EventNexus.Mailbox,
  maxLogic.EventNexus.Threading.RawThread;

procedure Require(aCondition: Boolean; const aMessage: string);
begin
  if not aCondition then
    raise Exception.Create(aMessage);
end;

procedure RunSample;
var
  lBus: ImaxBus;
  lCron: TmaxCron;
  lPlan, lInterval: IMaxCronEvent;
  lMailbox: ImaxMailbox;
  lPlanSub, lTickSub, lDefaultSub: ImaxSubscription;
  lPlanHit: TEvent;
  lTicks, lUnexpected: Integer;
  lRejected: Boolean;
begin
  lRejected := False;
  try
    CronPost(nil, 'sample.tick');
  except
    on EArgumentNilException do
      lRejected := True;
  end;
  Require(lRejected, 'Nil bus accepted');
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lMailbox := TmaxMailbox.Create;
  lTicks := 0;
  lUnexpected := 0;
  lPlanHit := TEvent.Create(nil, True, False, '');
  try
    lTickSub := maxBusObj(lBus).SubscribeNamedIn('sample.tick', lMailbox,
      procedure
      begin
        Inc(lTicks);
      end);
    lPlanSub := lBus.SubscribeNamed('sample.nightly',
      procedure
      begin
        lPlanHit.SetEvent;
      end);
    lDefaultSub := maxBus.SubscribeNamed('sample.nightly',
      procedure
      begin
        TInterlocked.Increment(lUnexpected);
      end);
    lCron := TmaxCron.Create(ctPortable);
    try
      lCron.DefaultInvokeMode := imThread;
      lPlan := lCron.Add('nightly', '0 2 * * *', CronPost(lBus, 'sample.nightly')).Run;
      lInterval := lCron.AddInterval('poll', 50, CronPost(lBus, 'sample.tick')).Run;
      Require(lPlan.RunNow, 'Cron run rejected');
      Require(lPlanHit.WaitFor(5000) = wrSignaled, 'No cron delivery');
      Require(lMailbox.PumpOne(5000), 'No interval delivery');
      Require(lTicks = 1, 'Interval bypassed mailbox');
      Require(lCron.Shutdown(5000, spWait), 'Shutdown timed out');
      lMailbox.PumpAll;
      Require(not lPlan.RunNow, 'Schedule admitted after shutdown');
      Require(not lInterval.RunNow, 'Interval admitted after shutdown');
      Require(not lMailbox.PumpOne(200), 'Unexpected tick after shutdown');
      Require(lUnexpected = 0, 'Default bus received isolated event');
    finally
      lCron.Free;
    end;
    lDefaultSub.Unsubscribe;
    lTickSub.Unsubscribe;
    lPlanSub.Unsubscribe;
  finally
    lPlanHit.Free;
  end;
end;

begin
  try
    RunSample;
    Writeln('PASS interval, cron, isolation, nil rejection and shutdown');
  except
    on e: Exception do
    begin
      Writeln(e.ClassName, ': ', e.Message);
      ExitCode := 1;
    end;
  end;
end.
