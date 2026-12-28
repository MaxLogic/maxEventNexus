unit MaxEventNexus.InvocationTrace.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.DeferredReset.Tests, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestInvocationTrace = class(TmaxTestCase)
  published
    procedure DirectAndAttributedPairs;
    procedure WildcardErrorTrace;
    procedure MailboxErrorsPropagate;
    procedure MailboxTracesOnlyInvokedItems;
    procedure DeferredAttributedFailure;
    procedure CancelledAsyncIsSilent;
  end;

implementation

type
  TTraceTarget = class
    Hits: Integer;
    [maxSubscribe]
    procedure Receive(const aValue: Integer);
    [maxSubscribe(TmaxDelivery.Async)]
    procedure Fail(const aValue: string);
  end;

procedure TTraceTarget.Receive(const aValue: Integer);
begin
  Inc(Hits);
end;

procedure TTraceTarget.Fail(const aValue: string);
begin
  raise Exception.Create(aValue);
end;

procedure Capture(aEvents: TList<TmaxDispatchTrace>);
begin
  maxSetDispatchTrace(
    procedure(const aTrace: TmaxDispatchTrace)
    begin
      aEvents.Add(aTrace);
    end);
end;

procedure TTestInvocationTrace.DirectAndAttributedPairs;
var
  lBus: ImaxBus;
  lTarget: TTraceTarget;
  lEvents: TList<TmaxDispatchTrace>;
  lTyped, lNamed: ImaxSubscription;
  i, lHits: Integer;
begin
  lBus := maxBus;
  lBus.Clear;
  lTarget := TTraceTarget.Create;
  lEvents := TList<TmaxDispatchTrace>.Create;
  lHits := 0;
  try
    AutoSubscribe(lTarget);
    lTyped := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        Inc(lHits);
      end);
    lNamed := lBus.SubscribeNamed('pair',
      procedure
      begin
        TThread.Sleep(20); // Known work to distinguish measured duration from a constant zero.
        Inc(lHits);
      end);
    Capture(lEvents);
    maxBusObj(lBus).Post<Integer>(1);
    lBus.PostNamed('pair');
    CheckEquals(2, lHits);
    CheckEquals(1, lTarget.Hits);
    CheckEquals(8, lEvents.Count);
    Check(lEvents[0].Kind = TraceEnqueue);
    Check(lEvents[5].Kind = TraceEnqueue);
    CheckEquals('Integer', lEvents[1].Topic);
    CheckEquals('PAIR', lEvents[6].Topic);
    Check(lEvents[7].DurationUs >= 1000, 'Missing end duration');
    for i in [1, 3, 6] do
    begin
      Check(lEvents[i].Kind = TraceInvokeStart);
      Check(lEvents[i + 1].Kind = TraceInvokeEnd);
      Check(lEvents[i].Delivery = Posting);
      Check(lEvents[i].SubscriberToken > 0);
      Check(lEvents[i].SubscriberToken = lEvents[i + 1].SubscriberToken);
      CheckEquals(lEvents[i].Topic, lEvents[i + 1].Topic);
    end;
  finally
    maxSetDispatchTrace(nil);
    lTyped := nil;
    lNamed := nil;
    AutoUnsubscribe(lTarget);
    lTarget.Free;
    lEvents.Free;
    lBus.Clear;
  end;
end;

procedure TTestInvocationTrace.WildcardErrorTrace;
var
  lBus: ImaxBus;
  lEvents: TList<TmaxDispatchTrace>;
  lSub: ImaxSubscription;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lEvents := TList<TmaxDispatchTrace>.Create;
  try
    lSub := maxBusObj(lBus).SubscribeNamedWildcard('pair.*',
      procedure
      begin
        TThread.Sleep(20); // Error duration includes handler work.
        raise Exception.Create('wild');
      end);
    Capture(lEvents);
    try
      lBus.PostNamed('pair.one');
      Check(False, 'Missing aggregate');
    except
      on e: EmaxDispatchError do
        CheckEquals('wild', e.Inner[0].Message);
    end;
    CheckEquals(3, lEvents.Count);
    Check(lEvents[1].Kind = TraceInvokeStart);
    Check(lEvents[2].Kind = TraceInvokeError);
    CheckEquals('PAIR.ONE', lEvents[2].Topic);
    CheckEquals('Exception', lEvents[2].ExceptionClassName);
    CheckEquals('wild', lEvents[2].ExceptionMessage);
    Check(lEvents[2].DurationUs >= 1000, 'Missing error duration');
    lSub.Unsubscribe;
  finally
    maxSetDispatchTrace(nil);
    lEvents.Free;
  end;
end;

procedure TTestInvocationTrace.MailboxErrorsPropagate;
var
  lBus: ImaxBus;
  lEvents: TList<TmaxDispatchTrace>;
  lMailbox: ImaxMailbox;
  lNamed, lTyped: ImaxSubscription;

  procedure ExpectError(const aTopic, aMessage: string);
  begin
    lEvents.Clear;
    try
      lMailbox.PumpOne(0);
      Check(False, 'Missing mailbox exception');
    except
      on e: EAbort do
        CheckEquals(aMessage, e.Message);
    end;
    CheckEquals(2, lEvents.Count);
    Check(lEvents[0].Kind = TraceInvokeStart);
    Check(lEvents[1].Kind = TraceInvokeError);
    CheckEquals(aTopic, lEvents[0].Topic);
    CheckEquals(aTopic, lEvents[1].Topic);
    Check(lEvents[0].Delivery = Posting);
    Check(lEvents[1].Delivery = Posting);
    CheckEquals('EAbort', lEvents[1].ExceptionClassName);
    CheckEquals(aMessage, lEvents[1].ExceptionMessage);
  end;

begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lMailbox := TmaxMailbox.Create;
  lEvents := TList<TmaxDispatchTrace>.Create;
  try
    lNamed := maxBusObj(lBus).SubscribeNamedIn('boom', lMailbox,
      procedure
      begin
        raise EAbort.Create('named');
      end);
    lTyped := maxBusObj(lBus).SubscribeIn<Integer>(lMailbox,
      procedure(const aValue: Integer)
      begin
        raise EAbort.Create('typed');
      end);
    Capture(lEvents);
    lBus.PostNamed('boom');
    maxBusObj(lBus).Post<Integer>(1);
    ExpectError('BOOM', 'named');
    ExpectError('Integer', 'typed');
    lNamed.Unsubscribe;
    lTyped.Unsubscribe;
  finally
    maxSetDispatchTrace(nil);
    lEvents.Free;
  end;
end;

procedure TTestInvocationTrace.MailboxTracesOnlyInvokedItems;
var
  lBus: ImaxBus;
  lEvents: TList<TmaxDispatchTrace>;
  lMailbox: ImaxMailbox;
  lCancelled, lLive, lTyped: ImaxSubscription;
  lHits: Integer;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lEvents := TList<TmaxDispatchTrace>.Create;
  lMailbox := TmaxMailbox.Create;
  lHits := 0;
  try
    lCancelled := maxBusObj(lBus).SubscribeNamedIn('skip', lMailbox,
      procedure
      begin
        Inc(lHits, 100);
      end);
    lLive := maxBusObj(lBus).SubscribeNamedIn('live', lMailbox,
      procedure
      begin
        Inc(lHits);
      end);
    lTyped := maxBusObj(lBus).SubscribeIn<Integer>(lMailbox,
      procedure(const aValue: Integer)
      begin
        Inc(lHits, aValue);
      end);
    Capture(lEvents);
    lBus.PostNamed('skip');
    lCancelled.Unsubscribe;
    lBus.PostNamed('live');
    maxBusObj(lBus).Post<Integer>(2);
    CheckEquals(3, lEvents.Count);
    lEvents.Clear;
    lMailbox.PumpAll;
    CheckEquals(3, lHits);
    CheckEquals(4, lEvents.Count);
    CheckEquals('LIVE', lEvents[0].Topic);
    CheckEquals('Integer', lEvents[2].Topic);
    Check(lEvents[0].Kind = TraceInvokeStart);
    Check(lEvents[1].Kind = TraceInvokeEnd);
    Check(lEvents[2].Kind = TraceInvokeStart);
    Check(lEvents[3].Kind = TraceInvokeEnd);
    Check(lEvents[0].Delivery = Posting);
    lLive.Unsubscribe;
    lTyped.Unsubscribe;
  finally
    maxSetDispatchTrace(nil);
    lEvents.Free;
  end;
end;

procedure TTestInvocationTrace.DeferredAttributedFailure;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lPrevious: IEventNexusScheduler;
  lTarget: TTraceTarget;
  lEvents: TList<TmaxDispatchTrace>;
begin
  lBus := maxBus;
  lBus.Clear;
  lPrevious := maxGetAsyncScheduler;
  lHeld := THeldScheduler.Create;
  lTarget := TTraceTarget.Create;
  lEvents := TList<TmaxDispatchTrace>.Create;
  try
    maxSetAsyncScheduler(lHeld);
    AutoSubscribe(lTarget);
    Capture(lEvents);
    maxBusObj(lBus).Post<string>('deferred');
    CheckEquals(0, maxBusObj(lBus).GetStatsFor<string>.ExceptionsTotal);
    lHeld.Drain;
    CheckEquals(1, maxBusObj(lBus).GetStatsFor<string>.ExceptionsTotal);
    CheckEquals(3, lEvents.Count);
    Check(lEvents[1].Kind = TraceInvokeStart);
    Check(lEvents[2].Kind = TraceInvokeError);
    Check(lEvents[2].Delivery = Async);
    CheckEquals('deferred', lEvents[2].ExceptionMessage);
  finally
    maxSetDispatchTrace(nil);
    AutoUnsubscribe(lTarget);
    lTarget.Free;
    lEvents.Free;
    maxSetAsyncScheduler(lPrevious);
    lBus.Clear;
  end;
end;

procedure TTestInvocationTrace.CancelledAsyncIsSilent;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lSub: ImaxSubscription;
  lEvents: TList<TmaxDispatchTrace>;
begin
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lEvents := TList<TmaxDispatchTrace>.Create;
  try
    lSub := lBus.SubscribeNamed('cancel',
      procedure
      begin
        raise Exception.Create('cancelled callback');
      end, Async);
    Capture(lEvents);
    lBus.PostNamed('cancel');
    CheckEquals(1, lHeld.Queue.Count);
    lSub.Unsubscribe;
    lHeld.Drain;
    CheckEquals(1, lEvents.Count);
    Check(lEvents[0].Kind = TraceEnqueue);
  finally
    maxSetDispatchTrace(nil);
    lEvents.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestInvocationTrace);

end.
