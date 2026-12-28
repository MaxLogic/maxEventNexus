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

procedure TTestNamedMetrics.ConcurrentCreationAndReads;
const
  cCount = 500;
var
  lOwner: ImaxBus;
  lBus: TmaxBus;
  lSub: ImaxSubscription;
  lReady: TEvent;
  lReader: TThread;
  i, lFinished, lHits, lReads: Integer;
begin
  lOwner := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lBus := maxBusObj(lOwner);
  lHits := 0;
  lReads := 0;
  lFinished := 0;
  lSub := lBus.SubscribeNamedWildcard('item.*',
    procedure
    begin
      Inc(lHits);
    end);
  lBus.PostNamed('item.0');
  lReady := TEvent.Create(nil, True, False, '');
  lReader := TThread.CreateAnonymousThread(
    procedure
    var
      lLast, lTotal: UInt64;
    begin
      lLast := 1;
      repeat
        lTotal := lBus.GetTotals.PostsTotal;
        if (lTotal < lLast) or (lTotal > cCount) or (lBus.GetStatsNamed('ITEM.0').PostsTotal <> 1) then
          raise Exception.Create('Invalid snapshot during publication');
        lLast := lTotal;
        Inc(lReads);
        lReady.SetEvent;
      until TInterlocked.CompareExchange(lFinished, 0, 0) <> 0;
    end);
  lReader.FreeOnTerminate := False;
  lReader.Start;
  try
    Check(lReady.WaitFor(5000) = wrSignaled);
    for i := 1 to cCount - 1 do
      lBus.PostNamed('item.' + IntToStr(i));
    TInterlocked.Exchange(lFinished, 1);
    lReader.WaitFor;
    Check(lReader.FatalException = nil);
    Check(lReads > 0);
    CheckEquals(cCount, lHits);
    CheckEquals(cCount, lBus.GetTotals.DeliveredTotal);
    for i := 0 to cCount - 1 do
      CheckEquals(1, lBus.GetStatsNamed('Item.' + IntToStr(i)).PostsTotal);
  finally
    TInterlocked.Exchange(lFinished, 1);
    lReader.Free;
    lReady.Free;
    lSub.Unsubscribe;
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
