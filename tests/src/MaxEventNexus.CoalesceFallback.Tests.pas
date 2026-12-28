unit MaxEventNexus.CoalesceFallback.Tests;

interface

uses
  System.Classes, System.Diagnostics, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.Coalesce.Tests, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestCoalesceFallback = class(TmaxTestCase)
  private
    procedure CheckFallback(aClear, aFail: Boolean);
  published
    procedure PositiveWindowSurvivesRejection;
    procedure ClearInvalidatesFallback;
    procedure AsyncHookReceivesFailure;
  end;

implementation

type
  TFallbackProbe = class
  public
    Done: TEvent;
    Watch: TStopwatch;
    Elapsed: Int64;
    Thread: TThreadID;
    Hits, Errors, Last: Integer;
    Fail: Boolean;
    procedure Receive(const aValue: Integer);
    procedure OnError(const aTopic: string; const aError: Exception);
  end;

procedure TFallbackProbe.Receive(const aValue: Integer);
begin
  Thread := TThread.CurrentThread.ThreadID;
  Elapsed := Watch.ElapsedMilliseconds;
  TInterlocked.Increment(Hits);
  Last := aValue;
  if Fail then
    raise Exception.Create('expected coalesced failure');
  Done.SetEvent;
end;

procedure TFallbackProbe.OnError(const aTopic: string; const aError: Exception);
begin
  TInterlocked.Increment(Errors);
  Done.SetEvent;
end;

procedure TTestCoalesceFallback.CheckFallback(aClear, aFail: Boolean);
var
  lBus: ImaxBus;
  lOld, lFresh: ImaxSubscription;
  lProbe: TFallbackProbe;
  lHandler: TmaxProcOf<Integer>;
  lPrevious: TOnAsyncError;
  lScheduler: IEventNexusScheduler;
begin
  lScheduler := maxGetAsyncScheduler;
  lBus := maxBus;
  lBus.Clear;
  lProbe := TFallbackProbe.Create;
  lProbe.Fail := aFail;
  lProbe.Done := TEvent.Create(nil, True, False, '');
  lPrevious := gAsyncError;
  try
    maxSetAsyncScheduler(TDelayedSubmitFailsScheduler.Create);
    maxSetAsyncErrorHandler(lProbe.OnError);
    lHandler := lProbe.Receive;
    lOld := maxBusObj(lBus).Subscribe<Integer>(lHandler);
    maxBusObj(lBus).EnableCoalesceOf<Integer>(
      function(const aValue: Integer): string
      begin
        Result := 'one';
      end, 80000);
    lProbe.Watch := TStopwatch.StartNew;
    maxBusObj(lBus).Post<Integer>(1);
    if aClear then
    begin
      lBus.Clear;
      lFresh := maxBusObj(lBus).Subscribe<Integer>(lHandler);
    end;
    maxBusObj(lBus).Post<Integer>(2);
    Check(lProbe.Done.WaitFor(5000) = wrSignaled);
    Check(lProbe.Thread <> TThread.CurrentThread.ThreadID, 'Fallback ran inline');
    Check(lProbe.Elapsed >= 70, 'Positive delay was lost');
    CheckEquals(1, lProbe.Hits);
    CheckEquals(2, lProbe.Last);
    CheckEquals(Ord(aFail), lProbe.Errors);
  finally
    if lFresh <> nil then
      lFresh.WaitAndUnsubscribe(5000);
    if lOld <> nil then
      lOld.WaitAndUnsubscribe(5000);
    maxBusObj(lBus).EnableCoalesceOf<Integer>(nil);
    maxSetAsyncErrorHandler(lPrevious);
    maxSetAsyncScheduler(lScheduler);
    lBus.Clear;
    lProbe.Done.Free;
    lProbe.Free;
  end;
end;

procedure TTestCoalesceFallback.PositiveWindowSurvivesRejection;
begin
  CheckFallback(False, False);
end;

procedure TTestCoalesceFallback.ClearInvalidatesFallback;
begin
  CheckFallback(True, False);
end;

procedure TTestCoalesceFallback.AsyncHookReceivesFailure;
begin
  CheckFallback(False, True);
end;

initialization
  TDUnitX.RegisterTestFixture(TTestCoalesceFallback);

end.
