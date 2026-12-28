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
  lPolicy: TmaxQueuePolicy;
  lStarted, lDone: TEvent;
  lThread: TThread;
  lOrder, lErrors: Integer;
begin
  lOrder := 0;
  lErrors := 0;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lPolicy := Default(TmaxQueuePolicy);
  lPolicy.MaxDepth := 1;
  lPolicy.Overflow := Block;
  maxBusObj(lBus).SetPolicyFor<Integer>(lPolicy);
  lStarted := TEvent.Create(nil, True, False, '');
  lDone := TEvent.Create(nil, True, False, '');
  lThread := TThread.CreateAnonymousThread(
    procedure
    begin
      lStarted.SetEvent;
      maxBusObj(lBus).Post<Integer>(3);
      lDone.SetEvent;
    end);
  lThread.FreeOnTerminate := False;
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      lOrder := lOrder * 10 + aValue;
      if aValue = 1 then
      begin
        maxBusObj(lBus).Post<Integer>(2);
        lThread.Start;
        if (lStarted.WaitFor(5000) <> wrSignaled) or (lDone.WaitFor(30) <> wrTimeout) then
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
    Check(lDone.WaitFor(3000) = wrSignaled, 'Blocked producer stranded');
    lThread.WaitFor;
    Check(lThread.FatalException = nil);
    CheckEquals(123, lOrder);
    CheckEquals(0, maxBusObj(lBus).GetStatsFor<Integer>.CurrentQueueDepth);
  finally
    lBus.Clear;
    lThread.Free;
    lSub.Unsubscribe;
    lStarted.Free;
    lDone.Free;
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
