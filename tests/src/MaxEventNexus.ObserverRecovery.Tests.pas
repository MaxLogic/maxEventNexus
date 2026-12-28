unit MaxEventNexus.ObserverRecovery.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestObserverRecovery = class(TmaxTestCase)
  published
    procedure ThrowingEnqueueTraceRecovers;
    procedure BlockedProducerWakes;
    procedure MetricReentryMakesProgress;
    procedure HandlerFailureStaysVisible;
    procedure ThrowingSamplerCannotSkipWork;
  end;

implementation

procedure TTestObserverRecovery.ThrowingEnqueueTraceRecovers;
var
  lBus: ImaxBus;
  lSub: ImaxSubscription;
  lHits, lErrors: Integer;
  lTyped: ImaxSubscription;
  lPrevious: TOnAsyncError;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lHits := 0;
  lErrors := 0;
  lPrevious := gAsyncError;
  lSub := lBus.SubscribeNamed('trace',
    procedure
    begin
      Inc(lHits);
    end);
  try
    maxSetAsyncErrorHandler(
      procedure(const aTopic: string; const aError: Exception)
      begin
        if aError.Message = 'observer' then
          Inc(lErrors);
      end);
    maxSetDispatchTrace(
      procedure(const aTrace: TmaxDispatchTrace)
      begin
        if aTrace.Kind = TraceEnqueue then
          raise Exception.Create('observer');
      end);
    lBus.PostNamed('trace');
    lTyped := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        Inc(lHits);
      end);
    maxBusObj(lBus).Post<Integer>(1);
    maxSetDispatchTrace(nil);
    lBus.PostNamed('trace');
    CheckEquals(3, lHits);
    CheckEquals(2, lErrors);
    lTyped.Unsubscribe;
    CheckEquals(0, maxBusObj(lBus).GetStatsNamed('trace').CurrentQueueDepth);
  finally
    maxSetDispatchTrace(nil);
    maxSetAsyncErrorHandler(lPrevious);
    lSub.Unsubscribe;
  end;
end;

procedure TTestObserverRecovery.MetricReentryMakesProgress;
var
  lBus: ImaxBus;
  lSub: ImaxSubscription;
  lThread: TThread;
  lDone: TEvent;
  lObserved, lHits: Integer;
  lProgress: Boolean;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lObserved := 0;
  lHits := 0;
  lProgress := False;
  lDone := TEvent.Create(nil, True, False, '');
  lSub := lBus.SubscribeNamed('metric',
    procedure
    begin
      TInterlocked.Increment(lHits);
    end);
  lThread := TThread.CreateAnonymousThread(
    procedure
    begin
      lBus.PostNamed('metric');
      lDone.SetEvent;
    end);
  lThread.FreeOnTerminate := False;
  try
    maxSetMetricSampleInterval(0);
    maxSetMetricCallback(
      procedure(const aName: string; const aStats: TmaxTopicStats)
      begin
        if (aStats.CurrentQueueDepth > 0) and (TInterlocked.CompareExchange(lObserved, 1, 0) = 0) then
        begin
          maxBusObj(lBus).GetStatsNamed('metric');
          lThread.Start;
          lProgress := lDone.WaitFor(3000) = wrSignaled;
        end;
      end);
    lBus.PostNamed('metric');
    CheckEquals(1, lObserved);
    lThread.WaitFor;
    Check(lProgress, 'Metric callback held the topic monitor');
    CheckEquals(2, lHits);
  finally
    maxSetMetricCallback(nil);
    maxSetMetricSampleInterval(1000);
    lThread.Free;
    lSub.Unsubscribe;
    lDone.Free;
  end;
end;

procedure TTestObserverRecovery.HandlerFailureStaysVisible;
var
  lBus: ImaxBus;
  lSub: ImaxSubscription;
  lMessage: string;
  lBefore: Int64;
  lPrevious: TOnAsyncError;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lPrevious := gAsyncError;
  lBefore := maxObserverFailureCount;
  lSub := lBus.SubscribeNamed('failure',
    procedure
    begin
      raise Exception.Create('subscriber');
    end, TmaxDelivery.Main);
  try
    maxSetDispatchTrace(
      procedure(const aTrace: TmaxDispatchTrace)
      begin
        if aTrace.Kind = TraceInvokeError then
          raise Exception.Create('trace');
      end);
    maxSetAsyncErrorHandler(
      procedure(const aTopic: string; const aError: Exception)
      begin
        raise Exception.Create('error hook');
      end);
    try
      lBus.PostNamed('failure');
    except
      on e: EmaxDispatchError do
        lMessage := e.Details[0].ExceptionMessage;
    end;
    CheckEquals('subscriber', lMessage);
    Check(maxObserverFailureCount >= lBefore + 2);
  finally
    maxSetDispatchTrace(nil);
    maxSetAsyncErrorHandler(lPrevious);
    lSub.Unsubscribe;
  end;
end;

procedure TTestObserverRecovery.ThrowingSamplerCannotSkipWork;
var
  lBus: ImaxBus;
  lSub: ImaxSubscription;
  lHits: Integer;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lHits := 0;
  lSub := lBus.SubscribeNamed('progress',
    procedure
    begin
      Inc(lHits);
    end);
  try
    maxSetMetricSampleInterval(0);
    maxSetMetricCallback(
      procedure(const aName: string; const aStats: TmaxTopicStats)
      begin
        if aStats.MaxQueueDepth > 0 then
          raise Exception.Create('sampler');
      end);
    lBus.PostNamed('progress');
    CheckEquals(1, lHits);
  finally
    maxSetMetricCallback(nil);
    maxSetMetricSampleInterval(1000);
    lSub.Unsubscribe;
  end;
end;

procedure TTestObserverRecovery.BlockedProducerWakes;
var
  lBus: ImaxBus;
  lSub: ImaxSubscription;
  lPolicy: TmaxQueuePolicy;
  lStarted, lDone: TEvent;
  lThread: TThread;
  lOrder: Integer;
begin
  lOrder := 0;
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
      end;
    end);
  try
    maxSetMetricSampleInterval(0);
    maxSetMetricCallback(
      procedure(const aName: string; const aStats: TmaxTopicStats)
      begin
        raise Exception.Create('metric failure');
      end);
    maxSetDispatchTrace(
      procedure(const aTrace: TmaxDispatchTrace)
      begin
        if aTrace.Kind = TraceEnqueue then
          raise Exception.Create('enqueue failure');
      end);
    maxBusObj(lBus).Post<Integer>(1);
    Check(lDone.WaitFor(3000) = wrSignaled, 'Blocked producer stranded');
    lThread.WaitFor;
    Check(lThread.FatalException = nil);
    CheckEquals(123, lOrder);
    CheckEquals(0, maxBusObj(lBus).GetStatsFor<Integer>.CurrentQueueDepth);
  finally
    maxSetDispatchTrace(nil);
    maxSetMetricCallback(nil);
    maxSetMetricSampleInterval(1000);
    lBus.Clear;
    lThread.Free;
    lSub.Unsubscribe;
    lStarted.Free;
    lDone.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestObserverRecovery);

end.
