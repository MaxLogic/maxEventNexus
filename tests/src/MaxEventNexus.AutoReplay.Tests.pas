unit MaxEventNexus.AutoReplay.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Threading.Adapter, maxLogic.EventNexus.Threading.TTask,
  MaxEventNexus.DeferredReset.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestAutoReplay = class(TmaxTestCase)
  private
    procedure RunSticky(const aScheduler: IEventNexusScheduler; const aTest: TProc<TmaxBus, THeldScheduler>);
  published
    procedure EveryTopicFamilyReplays;
    procedure KnownReceiverGetsNoSecondReplay;
    procedure NothingRetainedMeansNoReplay;
    procedure AsyncReplayComesBeforeLaterPosts;
    procedure ReplayRunsAfterEveryRegistration;
    procedure FailingReplayKeepsTheSubscription;
    procedure ReplayNeverRepeatsOrSkipsAnEvent;
  end;

implementation

const
  cName = 'auto.replay';
  cWaitMs = 30000;

type
  IReplayEvent = interface
    ['{0A2C3B1E-7B0C-4B0B-9A55-3E5C8C1C7D11}']
  end;

  TReplayEvent = class(TInterfacedObject, IReplayEvent)
  end;

  TFamilyReceiver = class
  public
    Seen: string;
    [maxSubscribe]
    procedure OnTyped(const aValue: Integer);
    [maxSubscribe(cName)]
    procedure OnNamed(const aValue: string);
    [maxSubscribe]
    procedure OnGuid(const aValue: IReplayEvent);
  end;

  TAsyncReceiver = class
  public
    Seen: string;
    [maxSubscribe(TmaxDelivery.Async)]
    procedure Receive(const aValue: Integer);
  end;

  // Leaves the bus as soon as the first method is called.
  TLeavingReceiver = class
  public
    Hits: Integer;
    [maxSubscribe]
    procedure First(const aValue: Integer);
    [maxSubscribe(cName)]
    procedure Second(const aValue: string);
  end;

  TFailingReceiver = class
  public
    Hits: Integer;
    [maxSubscribe]
    procedure Receive(const aValue: Integer);
  end;

  TSequenceReceiver = class
  public
    Bad, Hits, Last: Integer;
    [maxSubscribe(TmaxDelivery.Async)]
    procedure Receive(const aValue: Integer);
  end;

procedure TFamilyReceiver.OnTyped(const aValue: Integer);
begin
  Seen := Seen + 'T' + IntToStr(aValue);
end;

procedure TFamilyReceiver.OnNamed(const aValue: string);
begin
  Seen := Seen + 'N' + aValue;
end;

procedure TFamilyReceiver.OnGuid(const aValue: IReplayEvent);
begin
  Seen := Seen + 'G';
end;

procedure TAsyncReceiver.Receive(const aValue: Integer);
begin
  Seen := Seen + IntToStr(aValue);
end;

procedure TLeavingReceiver.First(const aValue: Integer);
begin
  Inc(Hits);
  AutoUnsubscribe(Self);
end;

procedure TLeavingReceiver.Second(const aValue: string);
begin
  Inc(Hits);
  AutoUnsubscribe(Self);
end;

procedure TFailingReceiver.Receive(const aValue: Integer);
begin
  Inc(Hits);
  if Hits = 1 then
    raise EConvertError.Create('expected');
end;

procedure TSequenceReceiver.Receive(const aValue: Integer);
begin
  if (Last <> 0) and (aValue <> Last + 1) then
    TInterlocked.Increment(Bad);
  Last := aValue;
  TInterlocked.Increment(Hits);
end;

// AutoSubscribe works on the shared bus. Leave it as we found it.
procedure TTestAutoReplay.RunSticky(const aScheduler: IEventNexusScheduler;
  const aTest: TProc<TmaxBus, THeldScheduler>);
var
  lBus: TmaxBus;
  lHeld: THeldScheduler;
  lPrevious, lScheduler: IEventNexusScheduler;
begin
  lHeld := nil;
  lScheduler := aScheduler;
  if lScheduler = nil then
  begin
    lHeld := THeldScheduler.Create;
    lScheduler := lHeld;
  end;
  lBus := maxBusObj(maxBus);
  lBus.Clear;
  lPrevious := maxGetAsyncScheduler;
  maxSetAsyncScheduler(lScheduler);
  lBus.EnableSticky<Integer>(True);
  lBus.EnableSticky<IReplayEvent>(True);
  lBus.EnableStickyNamed(cName, True);
  try
    aTest(lBus, lHeld);
  finally
    lBus.Clear;
    lBus.EnableStickyNamed(cName, False);
    lBus.EnableSticky<IReplayEvent>(False);
    lBus.EnableSticky<Integer>(False);
    maxSetAsyncScheduler(lPrevious);
  end;
end;

procedure TTestAutoReplay.EveryTopicFamilyReplays;
begin
  RunSticky(nil,
    procedure(aBus: TmaxBus; aHeld: THeldScheduler)
    var
      lReceiver: TFamilyReceiver;
    begin
      lReceiver := TFamilyReceiver.Create;
      try
        aBus.Post<Integer>(1);
        aBus.PostNamedOf<string>(cName, 'a');
        aBus.PostGuidOf<IReplayEvent>(TReplayEvent.Create);
        AutoSubscribe(lReceiver);
        CheckEquals('T1NaG', lReceiver.Seen, 'Every method needs the retained event of its topic');
        aBus.Post<Integer>(2);
        aBus.PostNamedOf<string>(cName, 'b');
        CheckEquals('T1NaGT2Nb', lReceiver.Seen);
      finally
        AutoUnsubscribe(lReceiver);
        lReceiver.Free;
      end;
    end);
end;

procedure TTestAutoReplay.KnownReceiverGetsNoSecondReplay;
begin
  RunSticky(nil,
    procedure(aBus: TmaxBus; aHeld: THeldScheduler)
    var
      lFirst, lSecond: TFamilyReceiver;
    begin
      lFirst := TFamilyReceiver.Create;
      lSecond := TFamilyReceiver.Create;
      try
        aBus.Post<Integer>(1);
        AutoSubscribe(lFirst);
        AutoSubscribe(lSecond);
        CheckEquals('T1', lFirst.Seen, 'Another registration must not repeat the event');
        CheckEquals('T1', lSecond.Seen);
        // A new registration of the same object starts over, like a new subscription.
        AutoSubscribe(lFirst);
        CheckEquals('T1T1', lFirst.Seen);
        aBus.Post<Integer>(2);
        CheckEquals('T1T1T2', lFirst.Seen);
        CheckEquals('T1T2', lSecond.Seen);
      finally
        AutoUnsubscribe(lSecond);
        AutoUnsubscribe(lFirst);
        lSecond.Free;
        lFirst.Free;
      end;
    end);
end;

procedure TTestAutoReplay.NothingRetainedMeansNoReplay;
begin
  RunSticky(nil,
    procedure(aBus: TmaxBus; aHeld: THeldScheduler)
    var
      lReceiver: TFamilyReceiver;
    begin
      lReceiver := TFamilyReceiver.Create;
      try
        AutoSubscribe(lReceiver);
        CheckEquals('', lReceiver.Seen);
        aBus.Post<Integer>(1);
        CheckEquals('T1', lReceiver.Seen, 'The first post must arrive once');
        AutoUnsubscribe(lReceiver);
        aBus.EnableSticky<Integer>(False);
        aBus.Post<Integer>(2);
        AutoSubscribe(lReceiver);
        CheckEquals('T1', lReceiver.Seen, 'A topic that is no longer sticky must not replay');
      finally
        AutoUnsubscribe(lReceiver);
        lReceiver.Free;
      end;
    end);
end;

procedure TTestAutoReplay.AsyncReplayComesBeforeLaterPosts;
begin
  RunSticky(nil,
    procedure(aBus: TmaxBus; aHeld: THeldScheduler)
    var
      lReceiver: TAsyncReceiver;
    begin
      lReceiver := TAsyncReceiver.Create;
      try
        aBus.Post<Integer>(1);
        AutoSubscribe(lReceiver);
        CheckEquals('', lReceiver.Seen, 'The replay follows the delivery mode of the method');
        aBus.Post<Integer>(2);
        aBus.Post<Integer>(3);
        aHeld.Drain;
        CheckEquals('123', lReceiver.Seen);
      finally
        AutoUnsubscribe(lReceiver);
        lReceiver.Free;
      end;
    end);
end;

procedure TTestAutoReplay.ReplayRunsAfterEveryRegistration;
begin
  RunSticky(nil,
    procedure(aBus: TmaxBus; aHeld: THeldScheduler)
    var
      lReceiver: TLeavingReceiver;
    begin
      lReceiver := TLeavingReceiver.Create;
      try
        aBus.Post<Integer>(1);
        aBus.PostNamedOf<string>(cName, 'a');
        AutoSubscribe(lReceiver);
        CheckEquals(1, lReceiver.Hits, 'The first replay left the bus with all methods');
        aBus.Post<Integer>(2);
        aBus.PostNamedOf<string>(cName, 'b');
        CheckEquals(1, lReceiver.Hits, 'A method stayed registered after AutoUnsubscribe');
      finally
        AutoUnsubscribe(lReceiver);
        lReceiver.Free;
      end;
    end);
end;

procedure TTestAutoReplay.FailingReplayKeepsTheSubscription;
begin
  RunSticky(nil,
    procedure(aBus: TmaxBus; aHeld: THeldScheduler)
    var
      lReceiver: TFailingReceiver;
    begin
      lReceiver := TFailingReceiver.Create;
      try
        aBus.Post<Integer>(1);
        // Like an explicit subscription, the registration itself succeeds.
        AutoSubscribe(lReceiver);
        CheckEquals(UInt64(1), aBus.GetStatsFor<Integer>.ExceptionsTotal);
        aBus.Post<Integer>(2);
        CheckEquals(2, lReceiver.Hits);
      finally
        AutoUnsubscribe(lReceiver);
        lReceiver.Free;
      end;
    end);
end;

procedure TTestAutoReplay.ReplayNeverRepeatsOrSkipsAnEvent;
const
  cRounds = 3000;
begin
  RunSticky(CreateTTaskScheduler,
    procedure(aBus: TmaxBus; aHeld: THeldScheduler)
    var
      i, lBad, lStop: Integer;
      lGroup: ImaxSubscription;
      lReceiver: TSequenceReceiver;
      lWorker: TThread;
    begin
      lBad := 0;
      lStop := 0;
      aBus.Post<Integer>(1);
      lWorker := NewTestWorker(
        procedure
        var
          lValue: Integer;
        begin
          lValue := 1;
          while TInterlocked.CompareExchange(lStop, 0, 0) = 0 do
          begin
            Inc(lValue);
            aBus.Post<Integer>(lValue);
            TThread.SpinWait(200);
          end;
        end);
      lWorker.Start;
      try
        for i := 1 to cRounds do
        begin
          lReceiver := TSequenceReceiver.Create;
          lGroup := AutoSubscribeWaitable(lReceiver);
          if not TSpinWait.SpinUntil(
            function: Boolean
            begin
              Result := TInterlocked.CompareExchange(lReceiver.Hits, 0, 0) >= 3;
            end, cWaitMs) or not lGroup.WaitAndUnsubscribe(cWaitMs) then
            Inc(lBad);
          Inc(lBad, lReceiver.Bad);
          lReceiver.Free;
        end;
      finally
        TInterlocked.Exchange(lStop, 1);
        lWorker.WaitFor;
        Check(lWorker.FatalException = nil);
        lWorker.Free;
      end;
      CheckEquals(0, lBad, 'A joining method got an event twice or missed one');
    end);
end;

initialization
  TDUnitX.RegisterTestFixture(TTestAutoReplay);

end.
