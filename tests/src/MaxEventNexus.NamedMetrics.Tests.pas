unit MaxEventNexus.NamedMetrics.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestNamedMetrics = class(TmaxTestCase)
  published
    procedure UnicodeExactWildcardAndStats;
    procedure UnicodeStickyAndPolicy;
    procedure AttributedPayloadUsesNameComparer;
    procedure OrdinalDoesNotExpandNames;
    procedure ConcurrentCreationAndReads;
    procedure CaseFoldedTotalsAfterClear;
    procedure RetainedIndexIsImmutable;
  end;

implementation

const
  cLower = #$0142'odz';
  cUpper = #$0141'ODZ';

type
  TNamedTarget = class
  public
    Value: Integer;
    [maxSubscribe(cLower)]
    procedure Receive(const aValue: Integer);
  end;

  TReaderProgress = record
    Finished, Reads: Integer;
  end;

procedure TNamedTarget.Receive(const aValue: Integer);
begin
  Inc(Value, aValue);
end;

procedure TTestNamedMetrics.UnicodeExactWildcardAndStats;
var
  lBus: ImaxBus;
  lExact, lWild: ImaxSubscription;
  lOrder, lMetric: string;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lExact := lBus.SubscribeNamed(cLower,
    procedure
    begin
      lOrder := lOrder + 'E';
    end);
  lWild := maxBusObj(lBus).SubscribeNamedWildcard(#$0142'*',
    procedure
    begin
      lOrder := lOrder + 'W';
    end);
  maxSetDispatchTrace(
    procedure(const aTrace: TmaxDispatchTrace)
    begin
      if aTrace.Kind = TraceInvokeStart then
        lMetric := aTrace.Topic;
    end);
  try
    lBus.PostNamed(cUpper);
    lBus.PostNamed(cLower);
    CheckEquals('EWEW', lOrder);
    CheckEquals(cUpper, lMetric);
    CheckEquals(2, maxBusObj(lBus).GetStatsNamed(cUpper).PostsTotal);
    CheckEquals(4, maxBusObj(lBus).GetStatsNamed(cLower).DeliveredTotal);
    CheckEquals(2, maxBusObj(lBus).GetTotals.PostsTotal);
  finally
    maxSetDispatchTrace(nil);
    lWild.Unsubscribe;
    lExact.Unsubscribe;
  end;
end;

procedure TTestNamedMetrics.UnicodeStickyAndPolicy;
var
  lOwner: ImaxBus;
  lBus: TmaxBus;
  lSub: ImaxSubscription;
  lValue: Integer;
begin
  lOwner := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lBus := maxBusObj(lOwner);
  lBus.SetQueuePresetNamed(cLower, TmaxQueuePreset.State);
  lBus.EnableStickyNamed(cUpper, True);
  lBus.PostNamedOf<Integer>(cLower, 3);
  lValue := 0;
  lSub := lBus.SubscribeNamedOf<Integer>(cUpper,
    procedure(const aValue: Integer)
    begin
      Inc(lValue, aValue);
    end);
  CheckEquals(3, lValue);
  CheckEquals(TmaxBus.PolicyForPreset(TmaxQueuePreset.State).MaxDepth, lBus.GetPolicyNamed(cUpper).MaxDepth);
  CheckEquals(1, lBus.GetStatsNamed(cUpper).PostsTotal);
  lBus.PostNamedOf<Integer>(cLower, 4);
  CheckEquals(7, lValue);
  CheckEquals(2, lBus.GetStatsNamed(cLower).PostsTotal);
  lSub.Unsubscribe;
end;

procedure TTestNamedMetrics.AttributedPayloadUsesNameComparer;
var
  lTarget: TNamedTarget;
begin
  maxBus.Clear;
  lTarget := TNamedTarget.Create;
  try
    AutoSubscribe(lTarget);
    maxBusObj.PostNamedOf<Integer>(cUpper, 7);
    maxBusObj.PostNamedOf<Integer>('a' + cLower, 9);
    CheckEquals(7, lTarget.Value);
  finally
    AutoUnsubscribe(lTarget);
    lTarget.Free;
    maxBus.Clear;
  end;
end;

procedure TTestNamedMetrics.OrdinalDoesNotExpandNames;
var
  lBus: ImaxBus;
  lSub: ImaxSubscription;
  lHits: Integer;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lHits := 0;
  lSub := lBus.SubscribeNamed('stra'#$00DF'e',
    procedure
    begin
      Inc(lHits);
    end);
  lBus.PostNamed('STRASSE');
  CheckEquals(0, lHits);
  lBus.PostNamed('STRA'#$00DF'E');
  CheckEquals(1, lHits);
  lSub.Unsubscribe;
end;

procedure TTestNamedMetrics.ConcurrentCreationAndReads;
const
  cCount = 500;
var
  lOwner: ImaxBus;
  lSub: ImaxSubscription;
  lReady: TEvent;
  lReader: TThread;
  i, lHits: Integer;
  lProgress: TReaderProgress;
begin
  lOwner := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lHits := 0;
  lProgress.Reads := 0;
  lProgress.Finished := 0;
  lSub := maxBusObj(lOwner).SubscribeNamedWildcard('item.*',
    procedure
    begin
      Inc(lHits);
    end);
  maxBusObj(lOwner).PostNamed('item.0');
  lReady := TEvent.Create(nil, True, False, '');
  lReader := NewTestWorker(
    procedure
    var
      lLast, lTotal: UInt64;
    begin
      lLast := 1;
      repeat
        lTotal := maxBusObj(lOwner).GetTotals.PostsTotal;
        if (lTotal < lLast) or (lTotal > cCount) or (maxBusObj(lOwner).GetStatsNamed('ITEM.0').PostsTotal <> 1) then
          raise Exception.Create('Invalid snapshot during publication');
        lLast := lTotal;
        Inc(lProgress.Reads);
        lReady.SetEvent;
      until TInterlocked.CompareExchange(lProgress.Finished, 0, 0) <> 0;
    end);
  lReader.Start;
  try
    Check(lReady.WaitFor(5000) = wrSignaled);
    for i := 1 to cCount - 1 do
      maxBusObj(lOwner).PostNamed('item.' + IntToStr(i));
    TInterlocked.Exchange(lProgress.Finished, 1);
    lReader.WaitFor;
    Check(lReader.FatalException = nil);
    Check(lProgress.Reads > 0);
    CheckEquals(cCount, lHits);
    CheckEquals(cCount, maxBusObj(lOwner).GetTotals.DeliveredTotal);
    for i := 0 to cCount - 1 do
      CheckEquals(1, maxBusObj(lOwner).GetStatsNamed('Item.' + IntToStr(i)).PostsTotal);
  finally
    TInterlocked.Exchange(lProgress.Finished, 1);
    lReader.Free;
    lReady.Free;
    lSub.Unsubscribe;
    lOwner.Clear;
  end;
end;

procedure TTestNamedMetrics.CaseFoldedTotalsAfterClear;
var
  lOwner: ImaxBus;
  lBus: TmaxBus;
  lWild, lTyped: ImaxSubscription;
  lHits: Integer;
begin
  lOwner := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lBus := maxBusObj(lOwner);
  lHits := 0;
  lWild := lBus.SubscribeNamedWildcard('A*',
    procedure
    begin
      Inc(lHits);
    end);
  lTyped := lBus.SubscribeNamedOf<Integer>('a',
    procedure(const aValue: Integer)
    begin
      Inc(lHits, aValue);
    end);
  lBus.PostNamed('a');
  lBus.PostNamed('A');
  lBus.PostNamedOf<Integer>('A', 3);
  CheckEquals(5, lHits);
  CheckEquals(3, lBus.GetStatsNamed('a').DeliveredTotal);
  CheckEquals(3, lBus.GetTotals.PostsTotal);
  lBus.Clear;
  Check(not lWild.IsActive);
  Check(not lTyped.IsActive);
  CheckEquals(0, lBus.GetStatsNamed('A').PostsTotal);
  CheckEquals(0, lBus.GetTotals.DeliveredTotal);
  lBus.PostNamed('A');
  CheckEquals(1, lBus.GetStatsNamed('a').PostsTotal);
  CheckEquals(1, lBus.GetTotals.PostsTotal);
end;

procedure TTestNamedMetrics.RetainedIndexIsImmutable;
var
  lOld, lNew: ImaxMetricsIndex;
  lFirst, lSecond: TNamedTopic;
  i: Integer;
begin
  lFirst := TNamedTopic.Create;
  lSecond := TNamedTopic.Create;
  try
    lFirst.AddPost;
    lSecond.AddPost;
    lSecond.AddPost;
    lOld := TmaxMetricsIndex.CreateEmpty;
    lOld := lOld.AddNamed('first', lFirst);
    lNew := lOld.AddNamed('FIRST', lSecond);
    for i := 1 to 100 do
      lNew := lNew.AddNamed(IntToStr(i), lSecond);
    CheckEquals(1, lOld.GetTotals.PostsTotal);
    CheckEquals(0, lOld.GetStatsNamed('100').PostsTotal);
    CheckEquals(1, lNew.GetStatsNamed('First').PostsTotal);
    CheckEquals(2, lNew.GetStatsNamed('100').PostsTotal);
    CheckEquals(201, lNew.GetTotals.PostsTotal);
  finally
    lOld := nil;
    lNew := nil;
    lSecond.Free;
    lFirst.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestNamedMetrics);

end.
