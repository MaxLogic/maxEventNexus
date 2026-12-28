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
    maxSetDispatchTrace(nil);
    lBus.PostNamed('trace');
    CheckEquals(2, lHits);
    CheckEquals(1, lErrors);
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

initialization
  TDUnitX.RegisterTestFixture(TTestObserverRecovery);

end.
