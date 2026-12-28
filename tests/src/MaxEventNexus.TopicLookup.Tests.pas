unit MaxEventNexus.TopicLookup.Tests;

interface

uses
  System.Classes, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.Testing;

type
  IFirstEvent = interface
    ['{1364DBA4-CF65-433F-8C5D-65A29C3169AA}']
  end;

  ISecondEvent = interface
    ['{BF91E63C-D9C7-4134-B608-840CD729BF94}']
  end;

  [TestFixture]
  TTestTopicLookup = class(TmaxTestCase)
  published
    procedure ConcurrentGuidStatsStayDistinct;
    procedure ConcurrentTypedAndGuidPostsStayOnTopic;
  end;

implementation

procedure RunTogether(const aWork: TProc);
var
  lWorkers: TArray<TThread>;
  lGate: TEvent;
  i: Integer;
begin
  lGate := TEvent.Create(nil, True, False, '');
  SetLength(lWorkers, 8);
  try
    for i := 0 to High(lWorkers) do
    begin
      lWorkers[i] := TThread.CreateAnonymousThread(
        procedure
        begin
          lGate.WaitFor(cMaxWaitInfinite);
          aWork();
        end);
      lWorkers[i].FreeOnTerminate := False;
      lWorkers[i].Start;
    end;
    lGate.SetEvent;
    for i := 0 to High(lWorkers) do
    begin
      lWorkers[i].WaitFor;
      if lWorkers[i].FatalException <> nil then
        raise Exception.Create(Exception(lWorkers[i].FatalException).Message);
    end;
  finally
    lGate.SetEvent;
    for i := 0 to High(lWorkers) do
      lWorkers[i].Free;
    lGate.Free;
  end;
end;

procedure TTestTopicLookup.ConcurrentGuidStatsStayDistinct;
var
  lBus: ImaxBus;
  lWrong: Integer;
  s1, s2: ImaxSubscription;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  s1 := maxBusObj(lBus).SubscribeGuidOf<IFirstEvent>(
    procedure(const aValue: IFirstEvent)
    begin
    end);
  s2 := maxBusObj(lBus).SubscribeGuidOf<ISecondEvent>(
    procedure(const aValue: ISecondEvent)
    begin
    end);
  try
    maxBusObj(lBus).PostGuidOf<IFirstEvent>(nil);
    maxBusObj(lBus).PostGuidOf<ISecondEvent>(nil);
    maxBusObj(lBus).PostGuidOf<ISecondEvent>(nil);
    lWrong := 0;
    RunTogether(
      procedure
      var
        i: Integer;
      begin
        for i := 1 to 100000 do
        begin
          if maxBusObj(lBus).GetStatsGuidOf<IFirstEvent>.PostsTotal <> 1 then
            TInterlocked.Increment(lWrong);
          if maxBusObj(lBus).GetStatsGuidOf<ISecondEvent>.PostsTotal <> 2 then
            TInterlocked.Increment(lWrong);
        end;
      end);
    CheckEquals(0, lWrong, 'GUID statistics crossed topics');
  finally
    s1.Unsubscribe;
    s2.Unsubscribe;
  end;
end;

procedure PostMixedTopics(const aBus: ImaxBus);
begin
  RunTogether(
    procedure
    var
      i: Integer;
    begin
      for i := 1 to 500 do
      begin
        maxBusObj(aBus).PostGuidOf<IFirstEvent>(nil);
        maxBusObj(aBus).Post<Integer>(42);
        maxBusObj(aBus).PostGuidOf<ISecondEvent>(nil);
        maxBusObj(aBus).Post<string>('event');
        maxBusObj(aBus).PostGuidOf<ISecondEvent>(nil);
      end;
    end);
end;

procedure TTestTopicLookup.ConcurrentTypedAndGuidPostsStayOnTopic;
var
  lBus: ImaxBus;
  lFirst, lSecond, lInt, lText, lWrong: Integer;
  lSubs: array[1..4] of ImaxSubscription;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lFirst := 0;
  lSecond := 0;
  lInt := 0;
  lText := 0;
  lWrong := 0;
  lSubs[1] := maxBusObj(lBus).SubscribeGuidOf<IFirstEvent>(
    procedure(const aValue: IFirstEvent)
    begin
      TInterlocked.Increment(lFirst);
    end);
  lSubs[2] := maxBusObj(lBus).SubscribeGuidOf<ISecondEvent>(
    procedure(const aValue: ISecondEvent)
    begin
      TInterlocked.Increment(lSecond);
    end);
  lSubs[3] := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      if aValue <> 42 then
        TInterlocked.Increment(lWrong);
      TInterlocked.Increment(lInt);
    end);
  lSubs[4] := maxBusObj(lBus).Subscribe<string>(
    procedure(const aValue: string)
    begin
      if aValue <> 'event' then
        TInterlocked.Increment(lWrong);
      TInterlocked.Increment(lText);
    end);
  try
    PostMixedTopics(lBus);
    CheckEquals(4000, lFirst);
    CheckEquals(8000, lSecond);
    CheckEquals(4000, lInt);
    CheckEquals(4000, lText);
    CheckEquals(0, lWrong);
  finally
    lSubs[1].Unsubscribe;
    lSubs[2].Unsubscribe;
    lSubs[3].Unsubscribe;
    lSubs[4].Unsubscribe;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestTopicLookup);

end.
