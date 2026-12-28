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

procedure TTestCoalesceFallback.CheckFallback(aClear, aFail: Boolean);
var
  lBus: ImaxBus;
  lDone: TEvent;
  lOld, lFresh: ImaxSubscription;
  lWatch: TStopwatch;
  lElapsed: Int64;
  lThread: TThreadID;
  lHits, lErrors, lLast: Integer;
  lPrevious: TOnAsyncError;
  lScheduler: IEventNexusScheduler;
  lHandler: TmaxProcOf<Integer>;
begin
  lScheduler := maxGetAsyncScheduler;
  lBus := maxBus;
  lBus.Clear;
  lDone := TEvent.Create(nil, True, False, '');
  lHits := 0;
  lErrors := 0;
  lLast := 0;
  lElapsed := 0;
  lThread := 0;
  lPrevious := gAsyncError;
  try
    maxSetAsyncScheduler(TDelayedSubmitFailsScheduler.Create);
    maxSetAsyncErrorHandler(
      procedure(const aTopic: string; const aError: Exception)
      begin
        TInterlocked.Increment(lErrors);
        lDone.SetEvent;
      end);
    lHandler :=
      procedure(const aValue: Integer)
      begin
        lThread := TThread.CurrentThread.ThreadID;
        lElapsed := lWatch.ElapsedMilliseconds;
        TInterlocked.Increment(lHits);
        lLast := aValue;
        if aFail then
          raise Exception.Create('expected coalesced failure');
        lDone.SetEvent;
      end;
    lOld := maxBusObj(lBus).Subscribe<Integer>(lHandler);
    maxBusObj(lBus).EnableCoalesceOf<Integer>(
      function(const aValue: Integer): string
      begin
        Result := 'one';
      end, 80000);
    lWatch := TStopwatch.StartNew;
    maxBusObj(lBus).Post<Integer>(1);
    if aClear then
    begin
      lBus.Clear;
      lFresh := maxBusObj(lBus).Subscribe<Integer>(lHandler);
    end;
    maxBusObj(lBus).Post<Integer>(2);
    Check(lDone.WaitFor(5000) = wrSignaled);
    Check(lThread <> TThread.CurrentThread.ThreadID, 'Fallback ran inline');
    Check(lElapsed >= 70, 'Positive delay was lost');
    CheckEquals(1, lHits);
    CheckEquals(2, lLast);
    CheckEquals(Ord(aFail), lErrors);
  finally
    if lFresh <> nil then
      lFresh.WaitAndUnsubscribe(5000);
    if lOld <> nil then
      lOld.WaitAndUnsubscribe(5000);
    maxBusObj(lBus).EnableCoalesceOf<Integer>(nil);
    maxSetAsyncErrorHandler(lPrevious);
    maxSetAsyncScheduler(lScheduler);
    lBus.Clear;
    lDone.Free;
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
