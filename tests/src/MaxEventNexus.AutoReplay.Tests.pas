unit MaxEventNexus.AutoReplay.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Threading.Adapter, maxLogic.EventNexus.Threading.TTask,
  MaxEventNexus.Coalesce.Tests, MaxEventNexus.DeferredReset.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestAutoReplay = class(TmaxTestCase)
  private
    procedure RunSticky(const aScheduler: IEventNexusScheduler; const aTest: TProc<TmaxBus, THeldScheduler>);
    procedure JoinBusyTopic(const aCountFaults: TFunc<Integer>);
  published
    procedure ReferenceParameterReceivesItsValue;
    procedure ValueAndConstRecordsReceiveTheirFields;
    procedure OpenArrayIsNotAnInteger;
    procedure DynamicArrayKeepsItsLength;
    procedure NonDefaultCallingConventionIsRejected;
    procedure EveryTopicFamilyReplays;
    procedure SignalReplayCanLeaveTheGroup;
    procedure InvalidRegistrationLeavesNoSignal;
    procedure KnownReceiverGetsNoSecondReplay;
    procedure NothingRetainedMeansNoReplay;
    procedure AsyncReplayComesBeforeLaterPosts;
    procedure ReplayRunsAfterEveryRegistration;
    procedure PostDuringRegistrationSeesNoPartOfIt;
    procedure FailingReplayKeepsTheSubscription;
    procedure ReplayNeverRepeatsOrSkipsAnEvent;
    procedure PostingReplayComesBeforeLaterPosts;
    procedure ExplicitPostingReplayComesBeforeLaterPosts;
    procedure PostingAndAsyncReplaysShareASingleSlot;
  end;

implementation

const
  cName = 'auto.replay';
  cSignal = 'auto.replay.signal';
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

  TSignalReceiver = class
  public
    Hits: Integer;
    [maxSubscribe(cSignal)]
    procedure Leave;
    [maxSubscribe]
    procedure Receive(const aValue: Integer);
  end;

  TInvalidReceiver = class
  public
    Hits: Integer;
    [maxSubscribe(cSignal)]
    procedure OnSignal;
    [maxSubscribe]
    procedure Invalid(var aValue: Integer);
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

  // The signal replay posts while the payload methods are still unpublished.
  TInterruptedReceiver = class
  public
    Hits: Integer;
    [maxSubscribe]
    procedure First(const aValue: Integer);
    [maxSubscribe(cSignal)]
    procedure Interrupt;
    [maxSubscribe(cName)]
    procedure Second(const aValue: string);
  end;

  TFailingReceiver = class
  public
    Hits: Integer;
    [maxSubscribe]
    procedure Receive(const aValue: Integer);
  end;

  TMixedEvent = record
    Value: Integer;
  end;

  // Its Async method posts to the topic that replays to it.
  TMixedReceiver = class
  public
    Direct, Queued: string;
    [maxSubscribe]
    procedure OnDirect(const aValue: TMixedEvent);
    [maxSubscribe(TmaxDelivery.Async)]
    procedure OnQueued(const aValue: TMixedEvent);
  end;

  TSequenceReceiver = class
  public
    Bad, Hits, Last: Integer;
    procedure Count(const aValue: Integer);
  end;

  TAsyncSequence = class(TSequenceReceiver)
  public
    [maxSubscribe(TmaxDelivery.Async)]
    procedure Receive(const aValue: Integer);
  end;

  TPostingSequence = class(TSequenceReceiver)
  public
    [maxSubscribe]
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

procedure TSignalReceiver.Leave;
begin
  Inc(Hits);
  AutoUnsubscribe(Self);
end;

procedure TSignalReceiver.Receive(const aValue: Integer);
begin
  Inc(Hits);
end;

procedure TInvalidReceiver.OnSignal;
begin
  Inc(Hits);
end;

procedure TInvalidReceiver.Invalid(var aValue: Integer);
begin
  Inc(aValue);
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

procedure TInterruptedReceiver.First(const aValue: Integer);
begin
  Inc(Hits);
  AutoUnsubscribe(Self);
end;

procedure TInterruptedReceiver.Interrupt;
begin
  // Any thread can post at this moment.
  maxBusObj(maxBus).Post<Integer>(2);
end;

procedure TInterruptedReceiver.Second(const aValue: string);
begin
  Inc(Hits);
end;

procedure TFailingReceiver.Receive(const aValue: Integer);
begin
  Inc(Hits);
  if Hits = 1 then
    raise EConvertError.Create('expected');
end;

procedure PostMixed(aValue: Integer);
var
  lEvent: TMixedEvent;
begin
  lEvent.Value := aValue;
  maxBusObj(maxBus).Post<TMixedEvent>(lEvent);
end;

procedure TMixedReceiver.OnDirect(const aValue: TMixedEvent);
begin
  Direct := Direct + IntToStr(aValue.Value);
end;

procedure TMixedReceiver.OnQueued(const aValue: TMixedEvent);
begin
  Queued := Queued + IntToStr(aValue.Value);
  if aValue.Value = 1 then
    PostMixed(2);
end;

procedure TSequenceReceiver.Count(const aValue: Integer);
begin
  if (Last <> 0) and (aValue <> Last + 1) then
    TInterlocked.Increment(Bad);
  Last := aValue;
  TInterlocked.Increment(Hits);
end;

procedure TAsyncSequence.Receive(const aValue: Integer);
begin
  Count(aValue);
end;

procedure TPostingSequence.Receive(const aValue: Integer);
begin
  Count(aValue);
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

procedure TTestAutoReplay.SignalReplayCanLeaveTheGroup;
var
  lGroup: ImaxSubscription;
  lReceiver: TSignalReceiver;
begin
  lReceiver := TSignalReceiver.Create;
  maxBusObj.EnableStickyNamed(cSignal, True);
  try
    maxBus.PostNamed(cSignal);
    lGroup := AutoSubscribeWaitable(lReceiver);
    CheckEquals(1, lReceiver.Hits);
    maxBus.PostNamed(cSignal);
    maxBusObj.Post<Integer>(1);
    CheckEquals(1, lReceiver.Hits, 'AutoUnsubscribe in the signal replay must stop the whole group');
    Check(not lGroup.IsActive);
  finally
    maxBusObj.EnableStickyNamed(cSignal, False);
    AutoUnsubscribe(lReceiver);
    lReceiver.Free;
  end;
end;

procedure TTestAutoReplay.InvalidRegistrationLeavesNoSignal;
var
  lReceiver: TInvalidReceiver;
  lRejected: Boolean;
begin
  lReceiver := TInvalidReceiver.Create;
  try
    lRejected := False;
    try
      AutoSubscribe(lReceiver);
    except
      on EmaxInvalidSubscription do
        lRejected := True;
    end;
    Check(lRejected);
    maxBus.PostNamed(cSignal);
    CheckEquals(0, lReceiver.Hits, 'A rejected registration left an active signal handler');
  finally
    AutoUnsubscribe(lReceiver);
    lReceiver.Free;
  end;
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

procedure TTestAutoReplay.PostDuringRegistrationSeesNoPartOfIt;
begin
  RunSticky(nil,
    procedure(aBus: TmaxBus; aHeld: THeldScheduler)
    var
      lReceiver: TInterruptedReceiver;
    begin
      lReceiver := TInterruptedReceiver.Create;
      try
        aBus.EnableStickyNamed(cSignal, True);
        aBus.PostNamed(cSignal);
        aBus.Post<Integer>(1);
        AutoSubscribe(lReceiver);
        CheckEquals(1, lReceiver.Hits);
        aBus.Post<Integer>(3);
        aBus.PostNamedOf<string>(cName, 'a');
        CheckEquals(1, lReceiver.Hits, 'A method stayed registered after AutoUnsubscribe');
      finally
        aBus.EnableStickyNamed(cSignal, False);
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

// Stays on a busy topic for at least three events, then frees the receiver.
function CountSequenceFaults(aReceiver: TSequenceReceiver; const aSub: ImaxSubscription): Integer;
begin
  Result := 0;
  if not TSpinWait.SpinUntil(
    function: Boolean
    begin
      Result := TInterlocked.CompareExchange(aReceiver.Hits, 0, 0) >= 3;
    end, cWaitMs) then
    Inc(Result);
  // A method may still use the receiver after a timeout, so leak it rather than free it.
  Assert.IsTrue(aSub.WaitAndUnsubscribe(cWaitMs), 'The receiver never became idle');
  Inc(Result, aReceiver.Bad);
  aReceiver.Free;
end;

procedure TTestAutoReplay.ReplayNeverRepeatsOrSkipsAnEvent;
begin
  JoinBusyTopic(
    function: Integer
    var
      lReceiver: TSequenceReceiver;
    begin
      lReceiver := TAsyncSequence.Create;
      Result := CountSequenceFaults(lReceiver, AutoSubscribeWaitable(lReceiver));
    end);
end;

procedure TTestAutoReplay.PostingReplayComesBeforeLaterPosts;
begin
  JoinBusyTopic(
    function: Integer
    var
      lReceiver: TSequenceReceiver;
    begin
      lReceiver := TPostingSequence.Create;
      Result := CountSequenceFaults(lReceiver, AutoSubscribeWaitable(lReceiver));
    end);
end;

procedure TTestAutoReplay.ExplicitPostingReplayComesBeforeLaterPosts;
begin
  JoinBusyTopic(
    function: Integer
    var
      lReceiver: TSequenceReceiver;
    begin
      lReceiver := TSequenceReceiver.Create;
      Result := CountSequenceFaults(lReceiver, maxBusObj(maxBus).Subscribe<Integer>(lReceiver.Count));
    end);
end;

procedure TTestAutoReplay.PostingAndAsyncReplaysShareASingleSlot;
begin
  // The scheduler runs the Async method at once, as the last fallback of the built-in schedulers does.
  RunSticky(TZeroDelayInlineScheduler.Create,
    procedure(aBus: TmaxBus; aHeld: THeldScheduler)
    var
      lReceiver: TMixedReceiver;
      lWorker: TThread;
    begin
      aBus.EnableSticky<TMixedEvent>(True);
      aBus.SetPolicyFor<TMixedEvent>(SingleSlotBlockPolicy);
      PostMixed(1);
      lReceiver := TMixedReceiver.Create;
      lWorker := NewTestWorker(
        procedure
        begin
          AutoSubscribe(lReceiver);
        end);
      try
        lWorker.Start;
        if not TSpinWait.SpinUntil(
          function: Boolean
          begin
            Result := lWorker.Finished;
          end, 2000) then
          // Clear releases a blocked thread.
          aBus.Clear;
        lWorker.WaitFor;
        CheckEquals('12/12', lReceiver.Direct + '/' + lReceiver.Queued);
      finally
        lWorker.Free;
        AutoUnsubscribe(lReceiver);
        lReceiver.Free;
        aBus.EnableSticky<TMixedEvent>(False);
      end;
    end);
end;

procedure TTestAutoReplay.JoinBusyTopic(const aCountFaults: TFunc<Integer>);
const
  cRounds = 3000;
begin
  RunSticky(CreateTTaskScheduler,
    procedure(aBus: TmaxBus; aHeld: THeldScheduler)
    var
      i, lBad, lStop: Integer;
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
          Inc(lBad, aCountFaults());
          if lBad <> 0 then
            Break;
        end;
      finally
        TInterlocked.Exchange(lStop, 1);
        lWorker.WaitFor;
        Check(lWorker.FatalException = nil);
        lWorker.Free;
      end;
      CheckEquals(0, lBad, 'A joining receiver got an event twice, missed one or got it out of order');
    end);
end;

type
  TOpenReceiver = class
  public
    [maxSubscribe]
    procedure Receive(const aValues: array of Integer);
  end;

  TDynamicReceiver = class
  public
    Count: Integer;
    [maxSubscribe]
    procedure Receive(const aValues: TArray<Integer>);
  end;

  TConventionReceiver = class
  public
    [maxSubscribe]
    procedure Receive(const aValue: Integer); stdcall;
  end;

procedure TOpenReceiver.Receive(const aValues: array of Integer);
begin
  raise Exception.Create('An open array needs a separate bound');
end;

procedure TDynamicReceiver.Receive(const aValues: TArray<Integer>);
begin
  Count := Length(aValues);
end;

procedure TConventionReceiver.Receive(const aValue: Integer);
begin
  raise Exception.Create('The dispatcher cannot call this convention');
end;

function RejectsSignature(aReceiver: TObject): Boolean;
begin
  try
    try
      AutoSubscribe(aReceiver);
      Result := False;
    except
      on EmaxInvalidSubscription do
        Result := True;
    end;
  finally
    AutoUnsubscribe(aReceiver);
    aReceiver.Free;
  end;
end;

procedure TTestAutoReplay.OpenArrayIsNotAnInteger;
begin
  Check(RejectsSignature(TOpenReceiver.Create), 'An open array was registered as its element type');
end;

procedure TTestAutoReplay.NonDefaultCallingConventionIsRejected;
begin
  Check(RejectsSignature(TConventionReceiver.Create), 'The call would use the wrong convention on Win32');
end;

procedure TTestAutoReplay.DynamicArrayKeepsItsLength;
var
  lReceiver: TDynamicReceiver;
begin
  lReceiver := TDynamicReceiver.Create;
  try
    AutoSubscribe(lReceiver);
    maxBusObj.Post<TArray<Integer>>([17, 18]);
    CheckEquals(2, lReceiver.Count);
  finally
    AutoUnsubscribe(lReceiver);
    lReceiver.Free;
  end;
end;

type
  TReferenceReceiver = class
  public
    Seen: Integer;
    [maxSubscribe]
    procedure Receive(const [ref] aValue: Integer);
  end;

  TPairEvent = record
    X, Y: Integer;
  end;

  TPairReceiver = class
  public
    ByValue, ByConst: TPairEvent;
    [maxSubscribe]
    procedure ReceiveValue(aPair: TPairEvent);
    [maxSubscribe]
    procedure ReceiveConst(const aPair: TPairEvent);
  end;

procedure TReferenceReceiver.Receive(const [ref] aValue: Integer);
begin
  // A mismatched method pointer would pass the integer itself as an address.
  if NativeUInt(@aValue) <> 37 then
    Seen := aValue;
end;

procedure TPairReceiver.ReceiveValue(aPair: TPairEvent);
begin
  ByValue := aPair;
end;

procedure TPairReceiver.ReceiveConst(const aPair: TPairEvent);
begin
  ByConst := aPair;
end;

procedure TTestAutoReplay.ReferenceParameterReceivesItsValue;
var
  lReceiver: TReferenceReceiver;
begin
  lReceiver := TReferenceReceiver.Create;
  try
    AutoSubscribe(lReceiver);
    maxBusObj.Post<Integer>(37);
    CheckEquals(37, lReceiver.Seen);
  finally
    AutoUnsubscribe(lReceiver);
    lReceiver.Free;
  end;
end;

procedure TTestAutoReplay.ValueAndConstRecordsReceiveTheirFields;
var
  lPair: TPairEvent;
  lReceiver: TPairReceiver;
begin
  lPair.X := 17;
  lPair.Y := 18;
  lReceiver := TPairReceiver.Create;
  try
    AutoSubscribe(lReceiver);
    maxBusObj.Post<TPairEvent>(lPair);
    CheckEquals(17, lReceiver.ByValue.X);
    CheckEquals(18, lReceiver.ByValue.Y);
    CheckEquals(17, lReceiver.ByConst.X);
    CheckEquals(18, lReceiver.ByConst.Y);
  finally
    AutoUnsubscribe(lReceiver);
    lReceiver.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestAutoReplay);

end.
