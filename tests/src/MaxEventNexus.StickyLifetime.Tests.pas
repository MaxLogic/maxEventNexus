unit MaxEventNexus.StickyLifetime.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils, System.TypInfo,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.DeferredReset.Tests, MaxEventNexus.Main.Tests,
  MaxEventNexus.Testing;

type
  [TestFixture]
  TTestStickyLifetime = class(TmaxTestCase)
  published
    procedure RejectedCallback;
    procedure RejectedTyped;
    procedure RejectedCoalesced;
    procedure RejectedNamed;
    procedure RejectedReplay;
    procedure BackgroundReplayKeepsItsPlace;
    procedure MainReplayKeepsItsPlace;
    procedure FullQueueNeverBlocksOrDropsAReplay;
    procedure ReplaySubmissionFailure;
    procedure ReplayHandlerFailure;
    procedure ClearReleasesPayload;
    procedure DisableReleasesPayload;
    procedure FreshReplayAfterReset;
    procedure CrossThreadFinalizer;
    procedure CanDisableOneStickySource;
    procedure PolicyCreationPreservesSticky;
    procedure ReentrantEnableWinsAfterClear;
    procedure ConcurrentFirstCreation;
    procedure GuidlessInterfaceDoesNotCastAnotherTopic;
  end;

implementation

type
  TRejectReplayScheduler = class(TmaxRawThreadScheduler)
  protected
    function CreateProcThread(const aProc: TmaxProc; aDelayMs: Integer): TThread; override;
  end;

  INoGuid = interface
    procedure Signal;
  end;

  IAnotherEvent = interface
    function Value: Integer;
  end;

  TTracked = class(TIntEvent)
  public
    Released: PInteger;
    OnRelease: TmaxProc;
    destructor Destroy; override;
  end;

function TRejectReplayScheduler.CreateProcThread(const aProc: TmaxProc; aDelayMs: Integer): TThread;
begin
  raise Exception.Create('replay rejected');
end;

// The scheduler still holds the replay when the next post arrives.
procedure TTestStickyLifetime.BackgroundReplayKeepsItsPlace;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lSeen: string;
  lSub: ImaxSubscription;
begin
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  maxBusObj(lBus).EnableSticky<Integer>(True);
  maxBusObj(lBus).Post<Integer>(1);
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      lSeen := lSeen + IntToStr(aValue);
    end, Background);
  RunTestWorker(
    procedure
    begin
      maxBusObj(lBus).Post<Integer>(2);
    end);
  lHeld.Drain;
  CheckEquals('12', lSeen);
  CheckEquals(2, maxBusObj(lBus).GetStatsFor<Integer>.DeliveredTotal);
  Check(lSub.IsActive);
end;

procedure TTestStickyLifetime.MainReplayKeepsItsPlace;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lSeen: string;
  lSub: ImaxSubscription;
begin
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  maxBusObj(lBus).EnableSticky<Integer>(True);
  maxBusObj(lBus).Post<Integer>(1);
  maxSetMainThreadPolicy(DegradeToAsync);
  try
    RunTestWorker(
      procedure
      begin
        lSub := maxBusObj(lBus).Subscribe<Integer>(
          procedure(const aValue: Integer)
          begin
            lSeen := lSeen + IntToStr(aValue);
          end, Main);
      end);
    maxBusObj(lBus).Post<Integer>(2);
    lHeld.Drain;
  finally
    maxSetMainThreadPolicy(DegradeToPosting);
  end;
  CheckEquals('12', lSeen);
  Check(lSub.IsActive);
end;

// A handler fills the only place of its topic and then adds a subscriber.
procedure TTestStickyLifetime.FullQueueNeverBlocksOrDropsAReplay;
var
  lBus: ImaxBus;
  lFirst, lLate: string;
  lOverflow: TmaxOverflow;
  lPolicy: TmaxQueuePolicy;
  lSubs: array[1..2] of ImaxSubscription;
  lWorker: TThread;
begin
  for lOverflow := Low(TmaxOverflow) to High(TmaxOverflow) do
  begin
    lFirst := '';
    lLate := '';
    lBus := TmaxBus.Create(THeldScheduler.Create);
    maxBusObj(lBus).EnableSticky<Integer>(True);
    lPolicy := SingleSlotBlockPolicy;
    lPolicy.Overflow := lOverflow;
    lPolicy.DeadlineUs := 5000000;
    maxBusObj(lBus).SetPolicyFor<Integer>(lPolicy);
    lSubs[1] := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        lFirst := lFirst + IntToStr(aValue);
        if aValue <> 1 then
          Exit;
        maxBusObj(lBus).Post<Integer>(2);
        lSubs[2] := maxBusObj(lBus).Subscribe<Integer>(
          procedure(const aLate: Integer)
          begin
            lLate := lLate + IntToStr(aLate);
          end);
      end);
    lWorker := NewTestWorker(
      procedure
      begin
        maxBusObj(lBus).Post<Integer>(1);
      end);
    try
      lWorker.Start;
      if not TSpinWait.SpinUntil(
        function: Boolean
        begin
          Result := lWorker.Finished;
        end, 2000) then
        // Clear releases a blocked thread.
        lBus.Clear;
      lWorker.WaitFor;
    finally
      lWorker.Free;
    end;
    CheckEquals('12/2', lFirst + '/' + lLate, GetEnumName(TypeInfo(TmaxOverflow), Ord(lOverflow)));
  end;
end;

procedure TTestStickyLifetime.ReplaySubmissionFailure;
var
  lBus: ImaxBus;
  lTyped, lNamed: ImaxSubscription;
  lErrors: string;
  lHits: Integer;
begin
  lBus := TmaxBus.Create(TRejectReplayScheduler.Create);
  lHits := 0;
  lErrors := '';
  maxBusObj(lBus).EnableSticky<Integer>(True);
  maxBusObj(lBus).EnableStickyNamed('signal', True);
  maxBusObj(lBus).Post<Integer>(1);
  lBus.PostNamed('signal');
  maxSetAsyncErrorHandler(
    procedure(const aTopic: string; const aError: Exception)
    begin
      lErrors := lErrors + aTopic + '=' + aError.Message + '/';
    end);
  try
    lTyped := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        Inc(lHits);
      end, Async);
    lNamed := lBus.SubscribeNamed('signal',
      procedure
      begin
        Inc(lHits);
      end, Async);
    Check(lNamed.IsActive and lTyped.IsActive);
    CheckEquals(0, lHits);
    CheckEquals('Integer=replay rejected/SIGNAL=replay rejected/', lErrors);
    CheckEquals(1, maxBusObj(lBus).GetStatsNamed('signal').ExceptionsTotal);
    CheckEquals(2, maxBusObj(lBus).GetTotals.ExceptionsTotal);
  finally
    maxSetAsyncErrorHandler(nil);
    lBus.Clear;
  end;
end;

procedure TTestStickyLifetime.ReplayHandlerFailure;
var
  lBus: ImaxBus;
  lTyped, lNamed: ImaxSubscription;
  lErrors: Integer;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lErrors := 0;
  maxBusObj(lBus).EnableSticky<Integer>(True);
  maxBusObj(lBus).EnableStickyNamed('signal', True);
  maxBusObj(lBus).Post<Integer>(1);
  lBus.PostNamed('signal');
  maxSetAsyncErrorHandler(
    procedure(const aTopic: string; const aError: Exception)
    begin
      Inc(lErrors);
    end);
  try
    lTyped := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        raise Exception.Create('typed replay');
      end, Main);
    lNamed := lBus.SubscribeNamed('signal',
      procedure
      begin
        raise Exception.Create('named replay');
      end, Main);
    Check(lNamed.IsActive and lTyped.IsActive);
    CheckEquals(2, maxBusObj(lBus).GetTotals.ExceptionsTotal);
    CheckEquals(2, lErrors);
  finally
    maxSetAsyncErrorHandler(nil);
    lBus.Clear;
  end;
end;

destructor TTracked.Destroy;
begin
  if Released <> nil then
    Inc(Released^);
  if Assigned(OnRelease) then
    OnRelease();
  inherited;
end;

procedure PostTracked(const aBus: ImaxBus; var aCount: Integer; aValue: Integer);
var
  lItem: TTracked;
  lValue: IIntEvent;
begin
  lItem := TTracked.Create(aValue);
  lItem.Released := @aCount;
  lValue := lItem;
  maxBusObj(aBus).Post<IIntEvent>(lValue);
  maxBusObj(aBus).PostNamedOf<IIntEvent>('value', lValue);
  maxBusObj(aBus).PostGuidOf<IIntEvent>(lValue);
end;

function FullMailbox: ImaxMailbox;
var
  lPolicy: TmaxMailboxPolicy;
begin
  lPolicy := Default(TmaxMailboxPolicy);
  lPolicy.MaxDepth := 1;
  lPolicy.Overflow := MailboxDropNewest;
  Result := TmaxMailbox.Create(lPolicy);
  if not Result.TryPost(procedure begin end) then
    raise Exception.Create('Cannot fill mailbox');
end;

function TrackedValue(var aReleased: Integer): IIntEvent;
var
  lItem: TTracked;
begin
  lItem := TTracked.Create(1);
  lItem.Released := @aReleased;
  Result := lItem;
end;

function TrackedCallback(var aReleased: Integer): TmaxProc;
var
  lValue: IIntEvent;
begin
  lValue := TrackedValue(aReleased);
  Result :=
    procedure
    begin
      raise Exception.CreateFmt('Rejected callback ran with %d', [lValue.GetValue]);
    end;
end;

function RejectCallback(var aReleased: Integer): Boolean;
begin
  Result := not FullMailbox.TryPost(TrackedCallback(aReleased));
end;

procedure TTestStickyLifetime.RejectedCallback;
var
  lReleased: Integer;
begin
  lReleased := 0;
  Check(RejectCallback(lReleased));
  CheckEquals(1, lReleased);
end;

function RejectTyped(var aReleased: Integer; aKeyed: Boolean): Boolean;
var
  lBus: ImaxBus;
  lSub: ImaxSubscription;
  lKey: TmaxKeyFunc<IIntEvent>;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lKey := nil;
  if aKeyed then
    lKey := function(const aValue: IIntEvent): string begin Result := 'key'; end;
  lSub := maxBusObj(lBus).SubscribeIn<IIntEvent>(FullMailbox,
    procedure(const aValue: IIntEvent) begin end, lKey);
  Result := not maxBusObj(lBus).TryPost<IIntEvent>(TrackedValue(aReleased));
  lSub.Unsubscribe;
end;

procedure TTestStickyLifetime.RejectedTyped;
var
  lReleased: Integer;
begin
  lReleased := 0;
  Check(RejectTyped(lReleased, False));
  CheckEquals(1, lReleased);
end;

procedure TTestStickyLifetime.RejectedCoalesced;
var
  lReleased: Integer;
begin
  lReleased := 0;
  Check(RejectTyped(lReleased, True));
  CheckEquals(1, lReleased);
end;

function RejectNamed(var aReleased: Integer; aReplay: Boolean): Boolean;
var
  lBus: ImaxBus;
  lSub: ImaxSubscription;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  if aReplay then
  begin
    maxBusObj(lBus).EnableStickyNamed('full', True);
    lBus.PostNamed('full');
  end;
  lSub := maxBusObj(lBus).SubscribeNamedIn('full', FullMailbox, TrackedCallback(aReleased));
  if not aReplay then
    lBus.PostNamed('full');
  Result := maxBusObj(lBus).GetStatsNamed('full').DroppedTotal = 1;
  lSub.Unsubscribe;
end;

procedure TTestStickyLifetime.RejectedNamed;
var
  lReleased: Integer;
begin
  lReleased := 0;
  Check(RejectNamed(lReleased, False));
  CheckEquals(1, lReleased);
end;

procedure TTestStickyLifetime.RejectedReplay;
var
  lReleased: Integer;
begin
  lReleased := 0;
  Check(RejectNamed(lReleased, True));
  CheckEquals(1, lReleased);
end;

procedure TTestStickyLifetime.ClearReleasesPayload;
var
  lBus: ImaxBus;
  lCount: Integer;
begin
  lCount := 0;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  maxBusObj(lBus).EnableSticky<IIntEvent>(True);
  PostTracked(lBus, lCount, 1);
  CheckEquals(0, lCount);
  lBus.Clear;
  CheckEquals(1, lCount);
  lBus.Clear;
  CheckEquals(1, lCount);
end;

procedure TTestStickyLifetime.DisableReleasesPayload;
var
  lBus: ImaxBus;
  lCount: Integer;
begin
  lCount := 0;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  maxBusObj(lBus).EnableSticky<IIntEvent>(True);
  PostTracked(lBus, lCount, 1);
  PostTracked(lBus, lCount, 2);
  CheckEquals(1, lCount);
  maxBusObj(lBus).EnableSticky<IIntEvent>(False);
  CheckEquals(2, lCount);
end;

procedure TTestStickyLifetime.FreshReplayAfterReset;
var
  lBus: ImaxBus;
  lCount, lSum: Integer;
  s1, s2, s3: ImaxSubscription;
  lCallback: TmaxProcOf<IIntEvent>;
begin
  lCount := 0;
  lSum := 0;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  maxBusObj(lBus).EnableSticky<IIntEvent>(True);
  PostTracked(lBus, lCount, 1);
  lBus.Clear;
  lCallback :=
    procedure(const aValue: IIntEvent)
    begin
      Inc(lSum, aValue.GetValue);
    end;
  s1 := maxBusObj(lBus).Subscribe<IIntEvent>(lCallback);
  CheckEquals(0, lSum);
  s1.Unsubscribe;
  PostTracked(lBus, lCount, 7);
  s1 := maxBusObj(lBus).Subscribe<IIntEvent>(lCallback);
  s2 := maxBusObj(lBus).SubscribeNamedOf<IIntEvent>('value', lCallback);
  s3 := maxBusObj(lBus).SubscribeGuidOf<IIntEvent>(lCallback);
  CheckEquals(21, lSum);
  s1.Unsubscribe;
  s2.Unsubscribe;
  s3.Unsubscribe;
  lBus.Clear;
  CheckEquals(2, lCount);
end;

procedure SendFinalizer(const aBus: ImaxBus; out aItem: TTracked; const aOnRelease: TmaxProc);
var
  lItem: TTracked;
  lValue: IIntEvent;
begin
  lItem := TTracked.Create(1);
  aItem := lItem;
  lItem.OnRelease := aOnRelease;
  lValue := lItem;
  maxBusObj(aBus).PostNamedOf<IIntEvent>('probe', lValue);
end;

procedure TTestStickyLifetime.CrossThreadFinalizer;
var
  lBus: ImaxBus;
  lDone: TEvent;
  lThread: TThread;
  lProbe: TTracked;
  lFinished: Boolean;
  lAction: Integer;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  for lAction := 0 to 1 do
  begin
    lDone := TEvent.Create(nil, True, False, '');
    lFinished := False;
    lThread := TThread.CreateAnonymousThread(
      procedure
      var
        lSub: ImaxSubscription;
      begin
        lSub := maxBusObj(lBus).SubscribeNamedOf<IIntEvent>('probe',
          procedure(const aValue: IIntEvent)
          begin
            raise Exception.Create('stale replay');
          end);
        lSub.Unsubscribe;
        lDone.SetEvent;
      end);
    lThread.FreeOnTerminate := False;
    try
      maxBusObj(lBus).EnableStickyNamed('probe', True);
      SendFinalizer(lBus, lProbe,
        procedure
        begin
          lProbe := nil;
          lThread.Start;
          lFinished := lDone.WaitFor(5000) = wrSignaled;
        end);
      if lAction = 0 then
        lBus.Clear
      else
        maxBusObj(lBus).EnableStickyNamed('probe', False);
      Check(lFinished, 'Finalizer did not run outside topic and family locks');
      lThread.WaitFor;
      Check(lThread.FatalException = nil);
    finally
      if lProbe <> nil then
        lProbe.OnRelease := nil;
      lThread.Free;
      lDone.Free;
    end;
  end;
end;

procedure TTestStickyLifetime.CanDisableOneStickySource;
var
  lBus: ImaxBus;
  lCount, lHits, i: Integer;
  lSub: ImaxSubscription;
begin
  lCount := 0;
  lHits := 0;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  for i := 1 to 2 do
  begin
    maxBusObj(lBus).EnableStickyNamed('value', True);
    maxBusObj(lBus).EnableSticky<IIntEvent>(True);
    PostTracked(lBus, lCount, 1);
    if i = 1 then
      maxBusObj(lBus).EnableSticky<IIntEvent>(False)
    else
      maxBusObj(lBus).EnableStickyNamed('VALUE', False);
    CheckEquals(i - 1, lCount);
    lSub := maxBusObj(lBus).SubscribeNamedOf<IIntEvent>('value',
      procedure(const aValue: IIntEvent)
      begin
        Inc(lHits);
      end);
    CheckEquals(i, lHits);
    lSub.Unsubscribe;
    maxBusObj(lBus).EnableStickyNamed('value', False);
    maxBusObj(lBus).EnableSticky<IIntEvent>(False);
    CheckEquals(i, lCount);
  end;
end;

procedure TTestStickyLifetime.PolicyCreationPreservesSticky;
var
  lBus: ImaxBus;
  lPolicy: TmaxQueuePolicy;
  lCount, lHits: Integer;
  lSubs: array[1..3] of ImaxSubscription;
  lCallback: TmaxProcOf<IIntEvent>;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lCount := 0;
  lHits := 0;
  lPolicy := Default(TmaxQueuePolicy);
  lPolicy.MaxDepth := 3;
  maxBusObj(lBus).EnableSticky<IIntEvent>(True);
  maxBusObj(lBus).EnableStickyNamed('signal', True);
  maxBusObj(lBus).SetQueuePresetForType(TypeInfo(IIntEvent), TmaxQueuePreset.State);
  maxBusObj(lBus).SetPolicyFor<IIntEvent>(lPolicy);
  maxBusObj(lBus).SetPolicyGuidOf<IIntEvent>(lPolicy);
  maxBusObj(lBus).SetPolicyNamed('signal', lPolicy);
  lBus.Clear;
  CheckEquals(3, maxBusObj(lBus).GetPolicyFor<IIntEvent>.MaxDepth);
  PostTracked(lBus, lCount, 1);
  lBus.PostNamed('signal');
  lCallback :=
    procedure(const aValue: IIntEvent)
    begin
      Inc(lHits);
    end;
  lSubs[1] := maxBusObj(lBus).Subscribe<IIntEvent>(lCallback);
  lSubs[2] := maxBusObj(lBus).SubscribeGuidOf<IIntEvent>(lCallback);
  lSubs[3] := lBus.SubscribeNamed('signal',
    procedure
    begin
      Inc(lHits);
    end);
  CheckEquals(3, lHits);
  lSubs[1].Unsubscribe;
  lSubs[2].Unsubscribe;
  lSubs[3].Unsubscribe;
  lBus.Clear;
  CheckEquals(1, lCount);
end;

procedure PostReentrant(const aBus: ImaxBus);
var
  lItem: TTracked;
  lValue: IIntEvent;
begin
  lItem := TTracked.Create(1);
  lItem.OnRelease :=
    procedure
    begin
      maxBusObj(aBus).EnableSticky<IIntEvent>(True);
    end;
  lValue := lItem;
  maxBusObj(aBus).Post<IIntEvent>(lValue);
end;

procedure TTestStickyLifetime.ReentrantEnableWinsAfterClear;
var
  lBus: ImaxBus;
  lHits: Integer;
  lSub: ImaxSubscription;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lHits := 0;
  maxBusObj(lBus).EnableSticky<IIntEvent>(True);
  maxBusObj(lBus).PostGuidOf<IIntEvent>(TIntEvent.Create(1));
  PostReentrant(lBus);
  maxBusObj(lBus).EnableSticky<IIntEvent>(False);
  lBus.Clear;
  maxBusObj(lBus).PostGuidOf<IIntEvent>(TIntEvent.Create(9));
  lSub := maxBusObj(lBus).SubscribeGuidOf<IIntEvent>(
    procedure(const aValue: IIntEvent)
    begin
      Inc(lHits, aValue.GetValue);
    end);
  CheckEquals(9, lHits);
  lSub.Unsubscribe;
end;

procedure TTestStickyLifetime.GuidlessInterfaceDoesNotCastAnotherTopic;
var
  lBus: ImaxBus;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  maxBusObj(lBus).SetPolicyGuidOf<IAnotherEvent>(Default(TmaxQueuePolicy));
  maxBusObj(lBus).EnableSticky<INoGuid>(True);
  maxBusObj(lBus).EnableSticky<INoGuid>(False);
end;

procedure TTestStickyLifetime.ConcurrentFirstCreation;
var
  lBus: ImaxBus;
  lThread: TThread;
  lReady: TEvent;
  lSub: ImaxSubscription;
  lHits, i: Integer;
begin
  lHits := 0;
  for i := 1 to 12 do
  begin
    lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
    lReady := TEvent.Create(nil, True, False, '');
    lThread := TThread.CreateAnonymousThread(
      procedure
      begin
        lReady.WaitFor(5000);
        maxBusObj(lBus).EnableSticky<Integer>(True);
      end);
    lThread.FreeOnTerminate := False;
    try
      lThread.Start;
      lReady.SetEvent;
      maxBusObj(lBus).SetPolicyFor<Integer>(Default(TmaxQueuePolicy));
      lThread.WaitFor;
      Check(lThread.FatalException = nil);
    finally
      lThread.Free;
      lReady.Free;
    end;
    lBus.Clear;
    maxBusObj(lBus).Post<Integer>(1);
    lSub := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        Inc(lHits, aValue);
      end);
    CheckEquals(i, lHits);
    lSub.Unsubscribe;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestStickyLifetime);

end.
