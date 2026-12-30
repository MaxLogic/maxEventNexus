unit MaxEventNexus.CoalesceReconfigure.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.Rtti, System.SyncObjs, System.SysUtils, System.TypInfo,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.DeferredReset.Tests, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestCoalesceReconfigure = class(TmaxTestCase)
  private
    function JoinWaitingPost(const aBus: ImaxBus; const aHandler: TmaxProcOf<Integer>): ImaxSubscription;
    procedure CheckBlockedFlush(aChange: Boolean);
    procedure CheckChange(aNewSelector, aReverse: Boolean);
  published
    procedure WaitingProducerUsesNewWindow;
    procedure RemovedWindowReportsInlineDelivery;
    procedure ChangeCancelsBlockedTimer;
    procedure BlockedTimerRearmsForLaterPosts;
    procedure LaterWindowCannotPassEarlierBatch;
    procedure WaitingAsyncPostUsesCurrentSettings;
    procedure FlushWaitsForEarlierKey;
    procedure SelectorFailureReleasesLaterKey;
    procedure ReentrantSelectorKeepsTheLaterPost;
    procedure ReconfigureInsideSelector;
    procedure WindowChangeRearms;
    procedure SelectorChangeIsolatesKeys;
    procedure StaleFlushCannotStarve;
  end;

implementation

procedure TTestCoalesceReconfigure.CheckChange(aNewSelector, aReverse: Boolean);
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lSub: ImaxSubscription;
  lKey: TmaxKeyFunc<Integer>;
  lOld: TmaxProc;
  lHits, lLast: Integer;
begin
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lHits := 0;
  lLast := 0;
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      Inc(lHits);
      lLast := aValue;
    end);
  lKey := function(const aValue: Integer): string
    begin
      Result := 'old';
    end;
  maxBusObj(lBus).EnableCoalesceOf<Integer>(lKey, 1000);
  maxBusObj(lBus).Post<Integer>(1);
  lOld := lHeld.Queue.Dequeue();
  if aNewSelector then
    lKey := function(const aValue: Integer): string
      begin
        Result := 'new';
      end;
  maxBusObj(lBus).EnableCoalesceOf<Integer>(lKey, 2000);
  maxBusObj(lBus).Post<Integer>(2);
  maxBusObj(lBus).Post<Integer>(3);
  CheckEquals(1, lHeld.Queue.Count);
  CheckEquals(2000, lHeld.LastDelayUs);
  if not aReverse then
    lOld();
  CheckEquals(0, lHits);
  lHeld.Step;
  if aReverse then
    lOld();
  CheckEquals(1, lHits);
  CheckEquals(3, lLast);
  maxBusObj(lBus).Post<Integer>(4);
  lHeld.Drain;
  CheckEquals(2, lHits);
  CheckEquals(4, lLast);
  maxBusObj(lBus).Post<Integer>(5);
  maxBusObj(lBus).EnableCoalesceOf<Integer>(nil);
  lHeld.Drain;
  CheckEquals(2, lHits);
  lSub.Unsubscribe;
end;

procedure TTestCoalesceReconfigure.WindowChangeRearms;
begin
  CheckChange(False, False);
end;

procedure TTestCoalesceReconfigure.SelectorChangeIsolatesKeys;
begin
  CheckChange(True, False);
end;

procedure TTestCoalesceReconfigure.StaleFlushCannotStarve;
begin
  CheckChange(True, True);
end;

procedure TTestCoalesceReconfigure.ReconfigureInsideSelector;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lSub: ImaxSubscription;
  lHits: Integer;
  lNewKey: TmaxKeyFunc<Integer>;
begin
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lHits := 0;
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      Inc(lHits, aValue);
    end);
  lNewKey := function(const aValue: Integer): string
    begin
      Result := 'new';
    end;
  maxBusObj(lBus).EnableCoalesceOf<Integer>(
    function(const aValue: Integer): string
    begin
      maxBusObj(lBus).EnableCoalesceOf<Integer>(lNewKey, 2000);
      Result := 'old';
    end, 1000);
  maxBusObj(lBus).Post<Integer>(1);
  CheckEquals(0, lHeld.Queue.Count);
  maxBusObj(lBus).Post<Integer>(2);
  lHeld.Drain;
  CheckEquals(2, lHits);
  lSub.Unsubscribe;
end;

procedure TTestCoalesceReconfigure.ReentrantSelectorKeepsTheLaterPost;
var
  lBus: ImaxBus;
  lFirst, lLate: ImaxSubscription;
  lFlushed, lRetained: Integer;
  lHeld: THeldScheduler;
begin
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lFlushed := 0;
  lRetained := 0;
  maxBusObj(lBus).EnableSticky<Integer>(True);
  maxBusObj(lBus).EnableCoalesceOf<Integer>(
    function(const aValue: Integer): string
    begin
      if aValue = 1 then
        maxBusObj(lBus).Post<Integer>(2);
      Result := 'same';
    end);
  try
    lFirst := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        lFlushed := aValue;
      end);
    maxBusObj(lBus).Post<Integer>(1);
    lLate := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        lRetained := aValue;
      end);
    lHeld.Drain;
    CheckEquals(2, lRetained);
    CheckEquals(lRetained, lFlushed, 'An earlier selector overwrote the latest event');
    Check(lFirst.IsActive and lLate.IsActive);
  finally
    maxBusObj(lBus).EnableCoalesceOf<Integer>(nil);
  end;
end;

procedure TTestCoalesceReconfigure.FlushWaitsForEarlierKey;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lSub: ImaxSubscription;
  lOrder: string;
begin
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  maxBusObj(lBus).EnableCoalesceOf<Integer>(
    function(const aValue: Integer): string
    begin
      if aValue = 2 then
      begin
        maxBusObj(lBus).Post<Integer>(3);
        lHeld.Step;
      end;
      Result := IntToStr(aValue);
    end);
  try
    lSub := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        lOrder := lOrder + IntToStr(aValue);
      end);
    maxBusObj(lBus).Post<Integer>(1);
    maxBusObj(lBus).Post<Integer>(2);
    lHeld.Drain;
    CheckEquals('123', lOrder, 'A timer passed an earlier unfinished selector');
    Check(lSub.IsActive);
  finally
    maxBusObj(lBus).EnableCoalesceOf<Integer>(nil);
  end;
end;

procedure TTestCoalesceReconfigure.SelectorFailureReleasesLaterKey;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lSub: ImaxSubscription;
  lOrder: string;
  lFailed: Boolean;
begin
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  maxBusObj(lBus).EnableCoalesceOf<Integer>(
    function(const aValue: Integer): string
    begin
      if aValue = 1 then
      begin
        maxBusObj(lBus).Post<Integer>(2);
        lHeld.Drain;
        raise EConvertError.Create('key');
      end;
      Result := 'same';
    end);
  try
    lSub := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        lOrder := lOrder + IntToStr(aValue);
      end);
    lFailed := False;
    try
      maxBusObj(lBus).Post<Integer>(1);
    except
      on EConvertError do
        lFailed := True;
    end;
    lHeld.Drain;
    Check(lFailed);
    CheckEquals('2', lOrder);
    Check(lSub.IsActive);
  finally
    maxBusObj(lBus).EnableCoalesceOf<Integer>(nil);
  end;
end;

function IntegerTopic(const aBus: ImaxBus): TmaxTopicBase;
var
  lContext: TRttiContext;
  lTopics: TmaxTypeTopicDict;
begin
  lContext := TRttiContext.Create;
  try
    lTopics := lContext.GetType(TmaxBus).GetField('fTyped').GetValue(maxBusObj(aBus)).AsObject as TmaxTypeTopicDict;
    Result := lTopics[TypeInfo(Integer)];
  finally
    lContext.Free;
  end;
end;

function TTestCoalesceReconfigure.JoinWaitingPost(const aBus: ImaxBus;
  const aHandler: TmaxProcOf<Integer>): ImaxSubscription;
var
  lGate: TTestGate;
  lThread: TThread;
  lTopic: TmaxTopicBase;
begin
  lTopic := IntegerTopic(aBus);
  lGate := TTestGate.Create;
  lThread := BlockedPoster(aBus, lGate);
  try
    // Hold the exact monitor that a producer needs to snapshot the async subscribers.
    TMonitor.Enter(lTopic);
    try
      lThread.Start;
      Check(lGate.Started.WaitFor(15000) = wrSignaled);
      Check(lGate.Done.WaitFor(50) = wrTimeout, 'Post did not wait for the topic');
      maxBusObj(aBus).EnableSticky<Integer>(True);
      Result := maxBusObj(aBus).Subscribe<Integer>(aHandler, TmaxDelivery.Async);
    finally
      TMonitor.Exit(lTopic);
    end;
    lThread.WaitFor;
    Check(lThread.FatalException = nil);
  finally
    lThread.Free;
    lGate.Free;
  end;
end;

procedure TTestCoalesceReconfigure.WaitingAsyncPostUsesCurrentSettings;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lLate, lReceived: Integer;
  lOld, lNew, lReplay: ImaxSubscription;
begin
  lReceived := 0;
  lLate := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lOld := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
    end, TmaxDelivery.Async);
  try
    lNew := JoinWaitingPost(lBus,
      procedure(const aValue: Integer)
      begin
        lReceived := aValue;
      end);
    lHeld.Drain;
    lReplay := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        lLate := aValue;
      end);
    CheckEquals(3, lReceived);
    CheckEquals(lReceived, lLate, 'Post saw the later subscriber but missed the earlier sticky setting');
    Check(lOld.IsActive and lNew.IsActive and lReplay.IsActive);
  finally
    lBus.Clear;
  end;
end;

function NewTimerWorker(aHeld: THeldScheduler; aGate: TTestGate = nil): TThread;
var
  lFlush: TmaxProc;
begin
  lFlush := aHeld.Queue.Dequeue();
  Result := NewTestWorker(
    procedure
    begin
      if aGate <> nil then
        aGate.Started.SetEvent;
      lFlush();
      if aGate <> nil then
        aGate.Done.SetEvent;
    end);
end;

procedure WaitForSnapshot(const aBus: ImaxBus; aThread: TThread);
var
  lTopic: TmaxTopicBase;
begin
  // Post as the timer takes its snapshot. The second window has just one key to sort.
  lTopic := IntegerTopic(aBus);
  while not aThread.Finished do
  begin
    if not TMonitor.TryEnter(lTopic) then
      Break;
    TMonitor.Exit(lTopic);
    TThread.Yield;
  end;
end;

function KeyByValue(const aValue: Integer): string;
begin
  Result := IntToStr(aValue);
end;

procedure TTestCoalesceReconfigure.LaterWindowCannotPassEarlierBatch;
const
  cKeys = 20000;
var
  i, lCount, lFirst: Integer;
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lSub: ImaxSubscription;
  lThread: TThread;
begin
  lCount := 0;
  lFirst := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  maxBusObj(lBus).EnableCoalesceOf<Integer>(KeyByValue);
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      Inc(lCount);
      if lCount = 1 then
        lFirst := aValue;
    end);
  for i := 1 to cKeys do
    maxBusObj(lBus).Post<Integer>(i);
  lThread := NewTimerWorker(lHeld);
  try
    lThread.Start;
    WaitForSnapshot(lBus, lThread);
    maxBusObj(lBus).Post<Integer>(cKeys + 1);
    lHeld.Drain;
    lThread.WaitFor;
    Check(lThread.FatalException = nil);
    CheckEquals(cKeys + 1, lCount);
    CheckEquals(1, lFirst, 'The next window overtook the earlier batch');
    Check(lSub.IsActive);
  finally
    lThread.Free;
    lBus.Clear;
  end;
end;

procedure TTestCoalesceReconfigure.CheckBlockedFlush(aChange: Boolean);
var
  lBus: ImaxBus;
  lGate: TTestGate;
  lHeld: THeldScheduler;
  lOrder: string;
  lSub: ImaxSubscription;
  lThread: TThread;
  lWoke: Boolean;
begin
  lWoke := False;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  maxBusObj(lBus).SetPolicyFor<Integer>(SingleSlotBlockPolicy);
  maxBusObj(lBus).EnableCoalesceOf<Integer>(KeyByValue);
  lGate := TTestGate.Create;
  lThread := nil;
  try
    lSub := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        lOrder := lOrder + IntToStr(aValue);
        if aValue <> 1 then
          Exit;
        maxBusObj(lBus).Post<Integer>(2);
        lHeld.Step;
        maxBusObj(lBus).Post<Integer>(3);
        lThread := NewTimerWorker(lHeld, lGate);
        lThread.Start;
        if (lGate.Started.WaitFor(15000) <> wrSignaled) or (lGate.Done.WaitFor(50) <> wrTimeout) then
          Exit;
        if aChange then
        begin
          maxBusObj(lBus).EnableCoalesceOf<Integer>(nil);
          lWoke := lGate.Done.WaitFor(5000) = wrSignaled;
        end else
          maxBusObj(lBus).Post<Integer>(4);
      end);
    maxBusObj(lBus).Post<Integer>(1);
    lHeld.Step;
    Check(lGate.Done.WaitFor(15000) = wrSignaled, 'Blocked timer did not finish');
    lThread.WaitFor;
    Check(lThread.FatalException = nil);
    lHeld.Drain;
    if aChange then
    begin
      Check(lWoke, 'Reconfiguration did not release a blocked timer');
      CheckEquals('12', lOrder);
    end else
      CheckEquals('1234', lOrder);
    Check(lSub.IsActive);
  finally
    lBus.Clear;
    lThread.Free;
    lGate.Free;
  end;
end;

procedure TTestCoalesceReconfigure.ChangeCancelsBlockedTimer;
begin
  CheckBlockedFlush(True);
end;

procedure TTestCoalesceReconfigure.BlockedTimerRearmsForLaterPosts;
begin
  CheckBlockedFlush(False);
end;

function NewWindowPoster(const aBus: ImaxBus; aGate: TTestGate): TThread;
begin
  Result := NewTestWorker(
    procedure
    begin
      aGate.Started.SetEvent;
      try
        if maxBusObj(aBus).PostResult<Integer>(3) <> TmaxPostResult.Coalesced then
          raise Exception.Create('PostResult missed the window used for delivery');
      finally
        aGate.Done.SetEvent;
      end;
    end);
end;

procedure TTestCoalesceReconfigure.WaitingProducerUsesNewWindow;
var
  lBus: ImaxBus;
  lGate: TTestGate;
  lHeld: THeldScheduler;
  lFirst, lJoiner: ImaxSubscription;
  lOrder: string;
  lThread: TThread;
begin
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  maxBusObj(lBus).SetPolicyFor<Integer>(SingleSlotBlockPolicy);
  lGate := TTestGate.Create;
  lThread := NewWindowPoster(lBus, lGate);
  try
    lFirst := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      var
        lTopic: TmaxTopicBase;
      begin
        lOrder := lOrder + IntToStr(aValue);
        if aValue <> 1 then
          Exit;
        maxBusObj(lBus).Post<Integer>(2);
        lThread.Start;
        Check(lGate.Started.WaitFor(15000) = wrSignaled);
        Check(lGate.Done.WaitFor(50) = wrTimeout);
        lTopic := IntegerTopic(lBus);
        TMonitor.Enter(lTopic);
        try
          maxBusObj(lBus).EnableCoalesceOf<Integer>(KeyByValue);
          lJoiner := maxBusObj(lBus).Subscribe<Integer>(
            procedure(const aLater: Integer)
            begin
              lOrder := lOrder + 'j' + IntToStr(aLater);
            end);
        finally
          TMonitor.Exit(lTopic);
        end;
      end);
    maxBusObj(lBus).Post<Integer>(1);
    Check(lGate.Done.WaitFor(5000) = wrSignaled);
    lThread.WaitFor;
    CheckEquals('12', lOrder, 'The waiting post bypassed the window');
    Check(lThread.FatalException = nil, 'PostResult missed the window used for delivery');
    lHeld.Drain;
    CheckEquals('123j3', lOrder);
    Check(lFirst.IsActive and lJoiner.IsActive);
  finally
    lBus.Clear;
    lThread.Free;
    lGate.Free;
  end;
end;

procedure TTestCoalesceReconfigure.RemovedWindowReportsInlineDelivery;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lHits: Integer;
  lResult: TmaxPostResult;
  lSub: ImaxSubscription;
begin
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lHits := 0;
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      Inc(lHits);
    end);
  maxBusObj(lBus).EnableCoalesceOf<Integer>(KeyByValue);
  // The first sample runs after the post starts, before it takes its receiver snapshot.
  maxSetMetricCallback(
    procedure(const aName: string; const aStats: TmaxTopicStats)
    begin
      maxBusObj(lBus).EnableCoalesceOf<Integer>(nil);
    end);
  try
    lResult := maxBusObj(lBus).PostResult<Integer>(1);
    CheckEquals(1, lHits);
    CheckEquals(0, lHeld.Queue.Count);
    Check(lResult = TmaxPostResult.DispatchedInline, 'An inline delivery was reported as coalesced');
    Check(lSub.IsActive);
  finally
    maxSetMetricCallback(nil);
    lBus.Clear;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestCoalesceReconfigure);

end.
