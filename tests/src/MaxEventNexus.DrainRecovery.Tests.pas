unit MaxEventNexus.DrainRecovery.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestDrainRecovery = class(TmaxTestCase)
  private
    procedure ChurnBackground(const aBus: ImaxBus; const aHandler: TmaxProcOf<Integer>;
      aThread: TThread; aGate: TTestGate);
    procedure CheckOwnerAdmission(aChangeLimit: Boolean);
    procedure CheckMixedFailure(const aPost: TProc; aIndex: Integer);
  published
    procedure ChangingStickyCannotLoseAPostBehindAnError;
    procedure JoiningBackgroundHandlerCanPostAgain;
    procedure RefusalCountsCompletedSubscribers;
    procedure OwnerCannotWaitForItsOwnQueue;
    procedure DirectOwnerCannotBlockAfterPolicyChange;
    procedure NestedRefusalKeepsPostingErrors;
    procedure BulkRefusalKeepsEarlierElement;
    procedure ReentrantFailureDrainsAcceptedWork;
    procedure BlockedProducerRecovers;
    procedure RemovingLimitWakesBlockedProducer;
    procedure NamedRefusalPreservesEarlierError;
    procedure ResetKeepsFreshOwner;
    procedure MultipleFailuresKeepOrder;
  end;

implementation

procedure TTestDrainRecovery.ReentrantFailureDrainsAcceptedWork;
var
  lBus: ImaxBus;
  lSub: ImaxSubscription;
  lHits, lErrors: Integer;
begin
  lHits := 0;
  lErrors := 0;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lSub := lBus.SubscribeNamed('next',
    procedure
    begin
      Inc(lHits);
      if lHits = 1 then
      begin
        lBus.PostNamed('next');
        raise Exception.Create('first');
      end;
    end);
  try
    try
      lBus.PostNamed('next');
    except
      on e: EmaxDispatchError do
      begin
        lErrors := e.Inner.Count;
        CheckEquals('first', e.Details[0].ExceptionMessage);
      end;
    end;
    CheckEquals(1, lErrors);
    CheckEquals(2, lHits);
    CheckEquals(0, maxBusObj(lBus).GetStatsNamed('next').CurrentQueueDepth);
  finally
    lSub.Unsubscribe;
  end;
end;

procedure TTestDrainRecovery.BlockedProducerRecovers;
var
  lBus: ImaxBus;
  lSub: ImaxSubscription;
  lGate: TTestGate;
  lThread: TThread;
  lOrder, lErrors: Integer;
begin
  lOrder := 0;
  lErrors := 0;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  maxBusObj(lBus).SetPolicyFor<Integer>(SingleSlotBlockPolicy);
  lGate := TTestGate.Create;
  lThread := BlockedPoster(lBus, lGate);
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      lOrder := lOrder * 10 + aValue;
      if aValue = 1 then
      begin
        maxBusObj(lBus).Post<Integer>(2);
        lThread.Start;
        if (lGate.Started.WaitFor(5000) <> wrSignaled) or (lGate.Done.WaitFor(30) <> wrTimeout) then
          raise Exception.Create('producer did not block');
        raise Exception.Create('owner failed');
      end;
    end);
  try
    try
      maxBusObj(lBus).Post<Integer>(1);
    except
      on e: EmaxDispatchError do
      begin
        lErrors := e.Inner.Count;
        CheckEquals('owner failed', e.Details[0].ExceptionMessage);
      end;
    end;
    CheckEquals(1, lErrors);
    Check(lGate.Done.WaitFor(3000) = wrSignaled, 'Blocked producer stranded');
    lThread.WaitFor;
    Check(lThread.FatalException = nil);
    CheckEquals(123, lOrder);
    CheckEquals(0, maxBusObj(lBus).GetStatsFor<Integer>.CurrentQueueDepth);
  finally
    lBus.Clear;
    lThread.Free;
    lSub.Unsubscribe;
    lGate.Free;
  end;
end;

procedure TTestDrainRecovery.RemovingLimitWakesBlockedProducer;
var
  lBus: ImaxBus;
  lGate: TTestGate;
  lOrder: Integer;
  lResumed: Boolean;
  lSub: ImaxSubscription;
  lThread: TThread;
begin
  lOrder := 0;
  lResumed := False;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  maxBusObj(lBus).SetPolicyFor<Integer>(SingleSlotBlockPolicy);
  lGate := TTestGate.Create;
  lThread := BlockedPoster(lBus, lGate);
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      lOrder := lOrder * 10 + aValue;
      if aValue <> 1 then
        Exit;
      maxBusObj(lBus).Post<Integer>(2);
      lThread.Start;
      if (lGate.Started.WaitFor(15000) <> wrSignaled) or (lGate.Done.WaitFor(50) <> wrTimeout) then
        raise Exception.Create('Producer did not wait for the full queue');
      maxBusObj(lBus).SetPolicyFor<Integer>(Default(TmaxQueuePolicy));
      lResumed := lGate.Done.WaitFor(5000) = wrSignaled;
      // Restore a finite limit so even a failed test can release its waiter while draining.
      maxBusObj(lBus).SetPolicyFor<Integer>(SingleSlotBlockPolicy);
    end);
  try
    maxBusObj(lBus).Post<Integer>(1);
    lThread.WaitFor;
    Check(lThread.FatalException = nil);
    Check(lResumed, 'Producer stayed blocked after removing the queue limit');
    CheckEquals(123, lOrder);
  finally
    lBus.Clear;
    lThread.Free;
    lSub.Unsubscribe;
    lGate.Free;
  end;
end;

procedure TTestDrainRecovery.NamedRefusalPreservesEarlierError;
var
  lBus: ImaxBus;
  lErrors: string;
  lFirst, lSecond: ImaxSubscription;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lFirst := lBus.SubscribeNamed('strict',
    procedure
    begin
      raise EConvertError.Create('first');
    end);
  lSecond := maxBusObj(lBus).SubscribeNamedWildcard('str*',
    procedure
    begin
      raise Exception.Create('Refused handler ran');
    end, TmaxDelivery.Main);
  maxSetMainThreadPolicy(TmaxMainThreadPolicy.Strict);
  try
    RunTestWorker(
      procedure
      begin
        try
          lBus.PostNamed('strict');
        except
          on e: EmaxDispatchError do
            lErrors := e.Details[0].ExceptionMessage + '/' + e.Details[1].ExceptionClassName;
          on e: EmaxMainThreadRequired do
            lErrors := e.ClassName;
        end;
      end);
    CheckEquals('first/EmaxMainThreadRequired', lErrors);
    Check(lFirst.IsActive and lSecond.IsActive);
  finally
    maxSetMainThreadPolicy(TmaxMainThreadPolicy.DegradeToPosting);
  end;
end;

procedure TTestDrainRecovery.ResetKeepsFreshOwner;
var
  lBus: ImaxBus;
  lOld, lFresh: ImaxSubscription;
  lStarted, lRelease: TEvent;
  lThread: TThread;
  lHits: Integer;
begin
  lHits := 0;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lStarted := TEvent.Create(nil, True, False, '');
  lRelease := TEvent.Create(nil, True, False, '');
  lThread := TThread.CreateAnonymousThread(
    procedure
    begin
      lBus.PostNamed('reset');
    end);
  lThread.FreeOnTerminate := False;
  lOld := lBus.SubscribeNamed('reset',
    procedure
    begin
      lBus.Clear;
      lFresh := lBus.SubscribeNamed('reset',
        procedure
        begin
          if TInterlocked.Increment(lHits) = 1 then
          begin
            lStarted.SetEvent;
            lRelease.WaitFor(10000);
          end;
        end);
      lThread.Start;
      if lStarted.WaitFor(5000) <> wrSignaled then
        raise Exception.Create('Fresh handler timed out');
      lBus.PostNamed('reset');
    end);
  try
    lBus.PostNamed('reset');
    CheckEquals(1, lHits, 'Old drain ran a second callback concurrently');
    lRelease.SetEvent;
    lThread.WaitFor;
    Check(lThread.FatalException = nil);
    CheckEquals(2, lHits);
  finally
    lRelease.SetEvent;
    lThread.Free;
    lOld := nil;
    lFresh := nil;
    lStarted.Free;
    lRelease.Free;
  end;
end;

procedure TTestDrainRecovery.MultipleFailuresKeepOrder;
var
  lBus: ImaxBus;
  lSub: ImaxSubscription;
  lErrors: Integer;
begin
  lErrors := 0;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      if aValue = 1 then
        maxBusObj(lBus).Post<Integer>(2);
      raise Exception.Create(IntToStr(aValue));
    end);
  try
    try
      maxBusObj(lBus).Post<Integer>(1);
    except
      on e: EmaxDispatchError do
      begin
        lErrors := e.Inner.Count;
        CheckEquals(2, Length(e.Details));
        CheckEquals('1', e.Details[0].ExceptionMessage);
        CheckEquals('2', e.Details[1].ExceptionMessage);
      end;
    end;
    CheckEquals(2, lErrors);
  finally
    lSub.Unsubscribe;
  end;
end;

procedure TTestDrainRecovery.CheckMixedFailure(const aPost: TProc; aIndex: Integer);
var
  lDetails: TArray<TmaxDispatchErrorDetail>;
  lPrevious: TmaxMainThreadPolicy;
begin
  lPrevious := gMainThreadPolicy;
  maxSetMainThreadPolicy(TmaxMainThreadPolicy.Strict);
  try
    RunTestWorker(
      procedure
      begin
        try
          aPost();
        except
          on e: EmaxDispatchError do
            lDetails := e.Details;
          on EmaxMainThreadRequired do
            lDetails := nil;
        end;
      end);
    CheckEquals(2, Length(lDetails), 'A strict refusal discarded the first handler error');
    CheckEquals('first', lDetails[0].ExceptionMessage);
    CheckEquals('EmaxMainThreadRequired', lDetails[1].ExceptionClassName);
    CheckEquals(lDetails[0].Topic, lDetails[1].Topic);
    Check(lDetails[1].Delivery = TmaxDelivery.Posting);
    Check(lDetails[1].SubscriberKind = TmaxDispatchSubscriberKind.Exact);
    Check(lDetails[1].SubscriberToken <> 0);
    CheckEquals(aIndex, lDetails[1].SubscriberIndex);
  finally
    maxSetMainThreadPolicy(lPrevious);
  end;
end;

function StrictBus(out aMain: ImaxSubscription): ImaxBus;
begin
  Result := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  aMain := Result.SubscribeNamed('ui',
    procedure
    begin
      raise Exception.Create('Refused handler ran');
    end, TmaxDelivery.Main);
end;

procedure TTestDrainRecovery.NestedRefusalKeepsPostingErrors;
var
  lBus: ImaxBus;
  lMain, lFirst, lSecond: ImaxSubscription;
begin
  lBus := StrictBus(lMain);
  try
    lFirst := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        raise EConvertError.Create('first');
      end);
    lSecond := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        lBus.PostNamed('ui');
      end);
    CheckMixedFailure(
      procedure
      begin
        maxBusObj(lBus).Post<Integer>(1);
      end, 1);
    Check(lMain.IsActive and lFirst.IsActive and lSecond.IsActive);
  finally
    lBus.Clear;
  end;
end;

procedure TTestDrainRecovery.BulkRefusalKeepsEarlierElement;
var
  lBus: ImaxBus;
  lHandler: TmaxProcOf<Integer>;
  lMain, lTyped, lNamed, lGuid: ImaxSubscription;
begin
  lBus := StrictBus(lMain);
  try
    lHandler :=
      procedure(const aValue: Integer)
      begin
        if aValue = 1 then
          raise EConvertError.Create('first');
        lBus.PostNamed('ui');
      end;
    lTyped := maxBusObj(lBus).Subscribe<Integer>(lHandler);
    lNamed := maxBusObj(lBus).SubscribeNamedOf<Integer>('many', lHandler);
    lGuid := maxBusObj(lBus).SubscribeGuidOf<IIntEvent>(
      procedure(const aValue: IIntEvent)
      begin
        lHandler(aValue.GetValue);
      end);
    CheckMixedFailure(
      procedure
      begin
        maxBusObj(lBus).PostMany<Integer>([1, 2]);
      end, 0);
    CheckMixedFailure(
      procedure
      begin
        maxBusObj(lBus).PostManyNamedOf<Integer>('many', [1, 2]);
      end, 0);
    CheckMixedFailure(
      procedure
      begin
        maxBusObj(lBus).PostManyGuidOf<IIntEvent>([IIntEvent(TIntEvent.Create(1)), IIntEvent(TIntEvent.Create(2))]);
      end, 0);
    Check(lMain.IsActive and lTyped.IsActive and lNamed.IsActive and lGuid.IsActive);
  finally
    lBus.Clear;
    lHandler := nil;
  end;
end;

procedure TTestDrainRecovery.OwnerCannotWaitForItsOwnQueue;
begin
  CheckOwnerAdmission(False);
end;

procedure TTestDrainRecovery.DirectOwnerCannotBlockAfterPolicyChange;
begin
  CheckOwnerAdmission(True);
end;

procedure TTestDrainRecovery.CheckOwnerAdmission(aChangeLimit: Boolean);
var
  lBus: ImaxBus;
  lGate: TTestGate;
  lOrder: Integer;
  lSub: ImaxSubscription;
  lThread: TThread;
  lAccepted: Boolean;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  if not aChangeLimit then
    maxBusObj(lBus).SetPolicyFor<Integer>(SingleSlotBlockPolicy);
  lGate := TTestGate.Create;
  lOrder := 0;
  lAccepted := True;
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      lOrder := lOrder * 10 + aValue;
      if aValue = 1 then
      begin
        if aChangeLimit then
          maxBusObj(lBus).SetPolicyFor<Integer>(SingleSlotBlockPolicy);
        maxBusObj(lBus).Post<Integer>(2);
        lGate.Started.SetEvent;
        lAccepted := maxBusObj(lBus).TryPost<Integer>(3);
      end;
    end);
  lThread := NewTestWorker(
    procedure
    begin
      maxBusObj(lBus).Post<Integer>(1);
      lGate.Done.SetEvent;
    end);
  try
    lThread.Start;
    Check(lGate.Started.WaitFor(5000) = wrSignaled);
    Check(lGate.Done.WaitFor(2000) = wrSignaled, 'The topic owner waited for itself to drain');
    lThread.WaitFor;
    Check(lThread.FatalException = nil);
    Check(not lAccepted);
    CheckEquals(12, lOrder);
    CheckEquals(1, maxBusObj(lBus).GetStatsFor<Integer>.DroppedTotal);
    Check(lSub.IsActive);
  finally
    maxBusObj(lBus).SetPolicyFor<Integer>(Default(TmaxQueuePolicy));
    lThread.Free;
    lBus.Clear;
    lGate.Free;
  end;
end;

function WorkerPostRefused(const aBus: ImaxBus; aValue: Integer): Boolean;
var
  lRefused: Boolean;
begin
  lRefused := False;
  RunTestWorker(
    procedure
    begin
      try
        maxBusObj(aBus).Post<Integer>(aValue);
      except
        on EmaxMainThreadRequired do
          lRefused := True;
      end;
    end);
  Result := lRefused;
end;

procedure TTestDrainRecovery.RefusalCountsCompletedSubscribers;
var
  lBus: ImaxBus;
  lHits: Integer;
  lMain, lFirst, lSecond: ImaxSubscription;
  lPrevious: TmaxMainThreadPolicy;
begin
  lBus := StrictBus(lMain);
  lHits := 0;
  lPrevious := gMainThreadPolicy;
  maxSetMainThreadPolicy(TmaxMainThreadPolicy.Strict);
  try
    lFirst := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        Inc(lHits);
      end);
    lSecond := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        lBus.PostNamed('ui');
      end);
    Check(WorkerPostRefused(lBus, 1));
    CheckEquals(1, maxBusObj(lBus).GetStatsFor<Integer>.DeliveredTotal);
    lSecond.Unsubscribe;
    lSecond := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        raise Exception.Create('Refused handler ran');
      end, TmaxDelivery.Main);
    Check(WorkerPostRefused(lBus, 2));
    CheckEquals(2, maxBusObj(lBus).GetStatsFor<Integer>.DeliveredTotal);
    CheckEquals(2, lHits);
    Check(lFirst.IsActive and lMain.IsActive and lSecond.IsActive);
  finally
    maxSetMainThreadPolicy(lPrevious);
    lBus.Clear;
  end;
end;

procedure TTestDrainRecovery.ChurnBackground(const aBus: ImaxBus; const aHandler: TmaxProcOf<Integer>;
  aThread: TThread; aGate: TTestGate);
const
  cRounds = 25000;
var
  i: Integer;
  lSub: ImaxSubscription;
begin
  lSub := maxBusObj(aBus).Subscribe<Integer>(aHandler, TmaxDelivery.Background);
  aThread.Start;
  Check(aGate.Started.WaitFor(5000) = wrSignaled, 'No background delivery');
  lSub.Unsubscribe;
  for i := 1 to cRounds do
  begin
    lSub := maxBusObj(aBus).Subscribe<Integer>(aHandler, TmaxDelivery.Background);
    lSub.Unsubscribe;
  end;
end;

procedure TTestDrainRecovery.JoiningBackgroundHandlerCanPostAgain;
var
  lCalls, lRejected: Integer;
  lBus: ImaxBus;
  lGate: TTestGate;
  lHandler: TmaxProcOf<Integer>;
  lKeep: ImaxSubscription;
  lThread: TThread;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lCalls := 0;
  lRejected := 0;
  lKeep := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
    end);
  lGate := TTestGate.Create;
  lHandler :=
    procedure(const aValue: Integer)
    begin
      if aValue <> 1 then
        Exit;
      Inc(lCalls);
      if lCalls = 1 then
        lGate.Started.SetEvent;
      maxBusObj(lBus).SetPolicyFor<Integer>(SingleSlotBlockPolicy);
      maxBusObj(lBus).Post<Integer>(2);
      if not maxBusObj(lBus).TryPost<Integer>(3) then
        Inc(lRejected);
      maxBusObj(lBus).SetPolicyFor<Integer>(Default(TmaxQueuePolicy));
    end;
  lThread := NewTestWorker(
    procedure
    begin
      try
        while not TThread.CheckTerminated do
          maxBusObj(lBus).Post<Integer>(1);
      finally
        lGate.Done.SetEvent;
      end;
    end);
  try
    ChurnBackground(lBus, lHandler, lThread, lGate);
    lThread.Terminate;
    Check(lGate.Done.WaitFor(3000) = wrSignaled, 'A joining receiver waited for its own queue');
    lThread.WaitFor;
    Check(lThread.FatalException = nil);
    CheckEquals(lCalls, lRejected);
    Check(lKeep.IsActive);
  finally
    lThread.Terminate;
    maxBusObj(lBus).SetPolicyFor<Integer>(Default(TmaxQueuePolicy));
    lThread.Free;
    lGate.Free;
    lBus.Clear;
  end;
end;

procedure PostAndCountErrors(const aBus: ImaxBus; aValue: Integer; var aErrors: Integer);
begin
  try
    maxBusObj(aBus).Post<Integer>(aValue);
  except
    on e: EmaxDispatchError do
      TInterlocked.Add(aErrors, Length(e.Details));
  end;
end;

procedure TTestDrainRecovery.ChangingStickyCannotLoseAPostBehindAnError;
const
  cRounds = 500;
var
  i, lErrors, lHits: Integer;
  lBus: ImaxBus;
  lGate: TTestGate;
  lSub: ImaxSubscription;
  lThread: TThread;
begin
  lErrors := 0;
  lHits := 0;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      if aValue = 2 then
        raise EConvertError.Create('competing post');
      Inc(lHits);
    end);
  lGate := TTestGate.Create;
  lThread := NewTestWorker(
    procedure
    var
      j: Integer;
    begin
      for j := 1 to cRounds do
      begin
        if lGate.Started.WaitFor(5000) <> wrSignaled then
          Exit;
        lGate.Started.ResetEvent;
        if lGate.Release.WaitFor(0) = wrSignaled then
          Exit;
        PostAndCountErrors(lBus, 2, lErrors);
        maxBusObj(lBus).EnableSticky<Integer>(True);
        lGate.Done.SetEvent;
      end;
    end);
  try
    lThread.Start;
    for i := 1 to cRounds do
    begin
      maxBusObj(lBus).EnableSticky<Integer>(False);
      lGate.Started.SetEvent;
      PostAndCountErrors(lBus, 1, lErrors);
      Check(lGate.Done.WaitFor(5000) = wrSignaled, 'Competing post stalled');
      lGate.Done.ResetEvent;
    end;
    lThread.WaitFor;
    Check(lThread.FatalException = nil);
    CheckEquals(cRounds, lHits, 'An error interrupted a post that had to retry');
    CheckEquals(cRounds, lErrors, 'Each failed delivery must reach a poster once');
    Check(lSub.IsActive);
  finally
    lGate.Release.SetEvent;
    lGate.Started.SetEvent;
    lThread.Free;
    lGate.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestDrainRecovery);

end.
