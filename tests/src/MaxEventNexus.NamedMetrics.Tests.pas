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
    procedure ConcurrentCreationAndReads;
    procedure CaseFoldedTotalsAfterClear;
    procedure RetainedIndexIsImmutable;
  end;

implementation

type
  TReaderProgress = record
    Finished, Reads: Integer;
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
