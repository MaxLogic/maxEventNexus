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
  published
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

initialization
  TDUnitX.RegisterTestFixture(TTestDrainRecovery);

end.
