unit MaxEventNexus.DeferredReset.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  THeldScheduler = class(TInterfacedObject, IEventNexusScheduler)
  public
    Queue: TQueue<TmaxProc>;
    LastDelayUs: Integer;
    constructor Create;
    destructor Destroy; override;
    procedure RunAsync(const aProc: TmaxProc);
    procedure RunOnMain(const aProc: TmaxProc);
    procedure RunDelayed(const aProc: TmaxProc; aDelayUs: Integer);
    function IsMainThread: Boolean;
    procedure Step;
    procedure Drain;
  end;

  TTrackedEvent = class(TInterfacedObject)
  private
    fCount: PInteger;
  public
    constructor Create(var aCount: Integer);
    destructor Destroy; override;
  end;

  [TestFixture]
  TTestDeferredReset = class(TmaxTestCase)
  published
    procedure ReplayDrainReportsMainOnce;
    procedure ScheduledFailuresArriveOnce;
    procedure LastOwnerStopsAnotherTopic;
    procedure BackgroundErrorsArriveOnce;
    procedure BusReleaseStopsBackgroundBacklog;
    procedure HeldBatchesReleaseOnClear;
    procedure InlineFailureReachesPosterBeforeHandoff;
    procedure OldCompletionCannotAdvanceNewQueue;
    procedure RejectedBatchReleasesBoxes;
    procedure DeadMainCannotRejectLiveAsync;
    procedure CancelAfterSubmission;
    procedure BacklogNeedsNoStack;
    procedure AbandonedBacklogKeepsTheTopicAlive;
  end;

implementation

constructor THeldScheduler.Create;
begin
  inherited Create;
  Queue := TQueue<TmaxProc>.Create;
end;

destructor THeldScheduler.Destroy;
begin
  Queue.Free;
  inherited;
end;

procedure THeldScheduler.RunAsync(const aProc: TmaxProc);
begin
  Queue.Enqueue(aProc);
end;

procedure THeldScheduler.RunOnMain(const aProc: TmaxProc);
begin
  RunAsync(aProc);
end;

procedure THeldScheduler.RunDelayed(const aProc: TmaxProc; aDelayUs: Integer);
begin
  LastDelayUs := aDelayUs;
  RunAsync(aProc);
end;

function THeldScheduler.IsMainThread: Boolean;
begin
  Result := False;
end;

procedure THeldScheduler.Step;
var
  fn: TmaxProc;
begin
  fn := Queue.Dequeue();
  fn();
end;

procedure THeldScheduler.Drain;
begin
  while Queue.Count > 0 do
    Step;
end;

constructor TTrackedEvent.Create(var aCount: Integer);
begin
  inherited Create;
  fCount := @aCount;
end;

destructor TTrackedEvent.Destroy;
begin
  TInterlocked.Increment(fCount^);
  inherited;
end;

procedure PostTracked(const aBus: ImaxBus; var aCount: Integer);
var
  lValue: IInterface;
begin
  lValue := TTrackedEvent.Create(aCount);
  maxBusObj(aBus).Post<IInterface>(lValue);
end;

procedure TTestDeferredReset.InlineFailureReachesPosterBeforeHandoff;
var
  lBus: ImaxBus;
  lFailure: string;
  lFirst, lNext: ImaxSubscription;
  lHeld: THeldScheduler;
  lHits: Integer;
begin
  lHits := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lFirst := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      raise EConvertError.Create('inline');
    end, TmaxDelivery.Main);
  lNext := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      Inc(lHits);
    end, TmaxDelivery.Background);
  try
    maxBusObj(lBus).Post<Integer>(1);
  except
    on e: EmaxDispatchError do
      lFailure := e.Details[0].ExceptionMessage;
  end;
  CheckEquals(0, lHits);
  lHeld.Drain;
  CheckEquals(1, lHits);
  CheckEquals('inline', lFailure, 'The scheduled callback took the earlier synchronous failure');
  Check(lFirst.IsActive and lNext.IsActive);
end;

procedure TTestDeferredReset.HeldBatchesReleaseOnClear;
var
  lHeld: THeldScheduler;
  lBus: ImaxBus;
  lSub: ImaxSubscription;
  lCount, lHits: Integer;
begin
  lCount := 0;
  lHits := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lSub := maxBusObj(lBus).Subscribe<IInterface>(
    procedure(const aValue: IInterface)
    begin
      Inc(lHits);
    end, TmaxDelivery.Async);
  PostTracked(lBus, lCount);
  PostTracked(lBus, lCount);
  lBus.Clear;
  lHeld.Drain;
  CheckEquals(0, lHits);
  CheckEquals(2, lCount);
  Check(not lSub.IsActive);
end;

// A worker runs the rest of a Background backlog inline. Each event must not call the next one.
procedure TTestDeferredReset.BacklogNeedsNoStack;
const
  cPosts = 50000;
var
  i, lBad, lHits: Integer;
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lSub: ImaxSubscription;
begin
  lBad := 0;
  lHits := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      Inc(lHits);
      if aValue <> lHits then
        Inc(lBad);
    end, TmaxDelivery.Background);
  for i := 1 to cPosts do
    maxBusObj(lBus).Post<Integer>(i);
  CheckEquals(1, lHeld.Queue.Count);
  RunTestWorker(lHeld.Drain);
  CheckEquals(cPosts, lHits);
  CheckEquals(0, lBad, 'The backlog must keep post order');
  Check(lSub.IsActive);
end;

procedure TTestDeferredReset.AbandonedBacklogKeepsTheTopicAlive;
var
  i, lHits: Integer;
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lSub: ImaxSubscription;
begin
  lHits := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      Inc(lHits);
    end, TmaxDelivery.Background);
  for i := 1 to 50000 do
    maxBusObj(lBus).Post<Integer>(i);
  lSub.Unsubscribe;
  lHeld.Drain;
  CheckEquals(0, lHits);
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      Inc(lHits);
    end, TmaxDelivery.Background);
  maxBusObj(lBus).Post<Integer>(1);
  lHeld.Drain;
  CheckEquals(1, lHits, 'Skipping the old events stopped the topic');
end;

procedure TTestDeferredReset.OldCompletionCannotAdvanceNewQueue;
var
  lHeld: THeldScheduler;
  lBus: ImaxBus;
  lOld, lNew: ImaxSubscription;
  lOrder: Integer;
begin
  lOrder := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lOld := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      lBus.Clear;
      lNew := maxBusObj(lBus).Subscribe<Integer>(
        procedure(const aFresh: Integer)
        begin
          lOrder := lOrder * 10 + aFresh;
        end, TmaxDelivery.Async);
      maxBusObj(lBus).Post<Integer>(2);
      maxBusObj(lBus).Post<Integer>(3);
    end, TmaxDelivery.Async);
  try
    maxBusObj(lBus).Post<Integer>(1);
    lHeld.Step;
    CheckEquals(1, lHeld.Queue.Count);
    lHeld.Drain;
    CheckEquals(23, lOrder);
    Check(not lOld.IsActive);
  finally
    lNew := nil;
    lOld := nil;
  end;
end;

procedure TTestDeferredReset.RejectedBatchReleasesBoxes;
var
  lHeld: THeldScheduler;
  lBus: ImaxBus;
  s1, s2: ImaxSubscription;
  lCount, lHits, lRejected: Integer;
begin
  lCount := 0;
  lHits := 0;
  lRejected := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  s1 := maxBusObj(lBus).Subscribe<IInterface>(
    procedure(const aValue: IInterface)
    begin
      Inc(lHits);
    end, TmaxDelivery.Main);
  s2 := maxBusObj(lBus).Subscribe<IInterface>(
    procedure(const aValue: IInterface)
    begin
      Inc(lHits);
    end, TmaxDelivery.Async);
  maxSetMainThreadPolicy(Strict);
  try
    RunTestWorker(
      procedure
      begin
        try
          PostTracked(lBus, lCount);
        except
          on EmaxMainThreadRequired do
            Inc(lRejected);
        end;
      end);
    CheckEquals(1, lRejected);
    CheckEquals(1, lCount);
    s1.Unsubscribe;
    PostTracked(lBus, lCount);
    lHeld.Drain;
    CheckEquals(1, lHits);
    CheckEquals(2, lCount);
    s2.Unsubscribe;
  finally
    maxSetMainThreadPolicy(DegradeToPosting);
  end;
end;

procedure TTestDeferredReset.DeadMainCannotRejectLiveAsync;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lTarget: TWeakTargetProbe;
  lThread: TThread;
  s1, s2: ImaxSubscription;
  lHits: Integer;
begin
  lHits := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lTarget := TWeakTargetProbe.Create;
  try
    s1 := maxBusObj(lBus).Subscribe<Integer>(lTarget.OnInt, TmaxDelivery.Main);
    s2 := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        Inc(lHits);
      end, TmaxDelivery.Async);
  finally
    lTarget.Free;
  end;
  maxSetMainThreadPolicy(Strict);
  try
    lThread := TThread.CreateAnonymousThread(
      procedure
      begin
        maxBusObj(lBus).Post<Integer>(1);
      end);
    lThread.FreeOnTerminate := False;
    try
      lThread.Start;
      lThread.WaitFor;
      Check(lThread.FatalException = nil, 'Dead receiver rejected the post');
    finally
      lThread.Free;
    end;
    lHeld.Drain;
    CheckEquals(1, lHits);
    Check(not s1.IsActive);
    s2.Unsubscribe;
  finally
    maxSetMainThreadPolicy(DegradeToPosting);
  end;
end;

procedure TTestDeferredReset.CancelAfterSubmission;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lTarget: TWeakTargetProbe;
  s1, s2: ImaxSubscription;
  lCount, lHits: Integer;
begin
  lCount := 0;
  lHits := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  s1 := maxBusObj(lBus).Subscribe<IInterface>(
    procedure(const aValue: IInterface)
    begin
      Inc(lHits);
    end, TmaxDelivery.Async);
  PostTracked(lBus, lCount);
  s1.Unsubscribe;
  TWeakTargetProbe.HitsInt := 0;
  lTarget := TWeakTargetProbe.Create;
  try
    s2 := maxBusObj(lBus).Subscribe<Integer>(lTarget.OnInt, TmaxDelivery.Async);
    maxBusObj(lBus).Post<Integer>(2);
  finally
    lTarget.Free;
  end;
  lHeld.Drain;
  CheckEquals(0, lHits);
  CheckEquals(1, lCount);
  CheckEquals(0, TWeakTargetProbe.HitsInt);
  Check(not s2.IsActive);
end;

procedure TTestDeferredReset.BackgroundErrorsArriveOnce;
var
  lBus: ImaxBus;
  lErrors: string;
  lFirst, lSecond: ImaxSubscription;
  lHeld: THeldScheduler;
begin
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lFirst := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      raise EConvertError.Create('a' + IntToStr(aValue));
    end, TmaxDelivery.Background);
  lSecond := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      raise EAbort.Create('b' + IntToStr(aValue));
    end, TmaxDelivery.Background);
  maxSetAsyncErrorHandler(
    procedure(const aTopic: string; const aError: Exception)
    begin
      lErrors := lErrors + aError.Message + '/';
    end);
  try
    maxBusObj(lBus).Post<Integer>(1);
    maxBusObj(lBus).Post<Integer>(2);
    RunTestWorker(lHeld.Drain);
    CheckEquals('a1/b1/a2/b2/', lErrors);
    CheckEquals(4, maxBusObj(lBus).GetTotals.ExceptionsTotal);
    Check(lFirst.IsActive and lSecond.IsActive);
  finally
    maxSetAsyncErrorHandler(nil);
  end;
end;

procedure TTestDeferredReset.BusReleaseStopsBackgroundBacklog;
var
  i, lHits, lReleased: Integer;
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lScheduler: IEventNexusScheduler;
  lSub: ImaxSubscription;
begin
  lHits := 0;
  lReleased := 0;
  lHeld := THeldScheduler.Create;
  lScheduler := lHeld;
  lBus := TmaxBus.Create(lScheduler);
  lSub := maxBusObj(lBus).Subscribe<IInterface>(
    procedure(const aValue: IInterface)
    begin
      Inc(lHits);
      lBus := nil;
    end, TmaxDelivery.Background);
  for i := 1 to 50 do
  begin
    PostTracked(lBus, lReleased);
    CheckEquals(0, lReleased, 'Premature release at post ' + IntToStr(i));
  end;
  RunTestWorker(lHeld.Drain);
  CheckEquals(1, lHits);
  CheckEquals(50, lReleased);
  Check(not lSub.IsActive);
end;

procedure TTestDeferredReset.LastOwnerStopsAnotherTopic;
var
  lBus: ImaxBus;
  lFirst, lSecond: ImaxSubscription;
  lHeld: THeldScheduler;
  lHits: Integer;
  lScheduler: IEventNexusScheduler;
begin
  lHits := 0;
  lHeld := THeldScheduler.Create;
  lScheduler := lHeld;
  lBus := TmaxBus.Create(lScheduler);
  lFirst := lBus.SubscribeNamed('first',
    procedure
    begin
      Inc(lHits);
      lBus := nil;
      lHeld.Step;
    end, TmaxDelivery.Async);
  lSecond := lBus.SubscribeNamed('second',
    procedure
    begin
      Inc(lHits, 10);
    end, TmaxDelivery.Async);
  lBus.PostNamed('first');
  lBus.PostNamed('second');
  CheckEquals(2, lHeld.Queue.Count);
  lHeld.Drain;
  CheckEquals(1, lHits, 'The first callback became the owner of the second');
  Check(not lFirst.IsActive and not lSecond.IsActive);
end;

procedure TTestDeferredReset.ScheduledFailuresArriveOnce;
var
  lBus: ImaxBus;
  lErrors: string;
  lHeld: THeldScheduler;
  lNamed, lPosting, lTyped: ImaxSubscription;
begin
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lTyped := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      raise EConvertError.Create('typed' + IntToStr(aValue));
    end, TmaxDelivery.Background);
  lNamed := lBus.SubscribeNamed('delayed',
    procedure
    begin
      raise EAbort.Create('named');
    end, TmaxDelivery.Background);
  lPosting := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      if aValue = 2 then
        raise EAbort.Create('posting');
    end);
  maxSetAsyncErrorHandler(
    procedure(const aTopic: string; const aError: Exception)
    var
      lDetail: TmaxDispatchErrorDetail;
    begin
      if aError is EmaxDispatchError then
      begin
        for lDetail in EmaxDispatchError(aError).Details do
          lErrors := lErrors + 'aggregate-' + lDetail.ExceptionMessage + '/';
      end else
        lErrors := lErrors + aError.Message + '/';
    end);
  try
    maxBusObj(lBus).PostDelayed<Integer>(1, 1);
    lBus.PostDelayedNamed('delayed', 1);
    RunTestWorker(lHeld.Drain);
    maxBusObj(lBus).EnableCoalesceOf<Integer>(
      function(const aValue: Integer): string
      begin
        Result := '';
      end, 1000);
    maxBusObj(lBus).Post<Integer>(2);
    RunTestWorker(lHeld.Drain);
    CheckEquals('typed1/named/typed2/aggregate-posting/', lErrors);
    CheckEquals(4, maxBusObj(lBus).GetTotals.ExceptionsTotal);
    Check(lNamed.IsActive and lPosting.IsActive and lTyped.IsActive);
  finally
    maxSetAsyncErrorHandler(nil);
  end;
end;

procedure TTestDeferredReset.ReplayDrainReportsMainOnce;
var
  lBus: ImaxBus;
  lErrors: string;
  lFirst, lJoiner: ImaxSubscription;
begin
  lBus := TmaxBus.Create(THeldScheduler.Create);
  maxBusObj(lBus).EnableSticky<Integer>(True);
  lFirst := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      if aValue = 2 then
        raise EConvertError.Create('main');
    end, TmaxDelivery.Main);
  maxBusObj(lBus).Post<Integer>(1);
  maxSetAsyncErrorHandler(
    procedure(const aTopic: string; const aError: Exception)
    begin
      lErrors := lErrors + aError.Message + '/';
    end);
  try
    lJoiner := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        if aValue = 1 then
          maxBusObj(lBus).Post<Integer>(2);
      end);
    CheckEquals('main/', lErrors);
    Check(lFirst.IsActive and lJoiner.IsActive);
  finally
    maxSetAsyncErrorHandler(nil);
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestDeferredReset);

end.
