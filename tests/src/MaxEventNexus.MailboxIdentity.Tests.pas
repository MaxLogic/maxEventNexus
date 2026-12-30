unit MaxEventNexus.MailboxIdentity.Tests;

interface

uses
  System.Classes, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestMailboxIdentity = class(TmaxTestCase)
  published
    procedure ClearReleasesMailboxProducer;
    procedure ClearDuringSelectionKeepsDirectWork;
    procedure PumpSkipsInactiveWork;
    procedure ClearSkipsDyingMailbox;
    procedure NamedTopicKeepsCaseSensitiveMailboxKeys;
    procedure SeparateBusesKeepBothSlots;
    procedure ClearOnlyPurgesOwner;
    procedure ForeignSlotCannotBypassCapacity;
  end;

implementation

function EmptyIntegerKey(const aValue: Integer): string;
begin
  Result := '';
end;

function EmptyEventKey(const aValue: IIntEvent): string;
begin
  Result := '';
end;

procedure TTestMailboxIdentity.NamedTopicKeepsCaseSensitiveMailboxKeys;
var
  lBus: ImaxBus;
  lMailbox: ImaxMailbox;
  lSub: ImaxSubscription;
  lValues: string;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lMailbox := TmaxMailbox.Create;
  lSub := maxBusObj(lBus).SubscribeNamedOfIn<string>('value', lMailbox,
    procedure(const aValue: string)
    begin
      lValues := lValues + aValue;
    end,
    function(const aValue: string): string
    begin
      Result := Copy(aValue, 1, 1);
    end);
  try
    maxBusObj(lBus).PostNamedOf<string>('VALUE', 'K1');
    maxBusObj(lBus).PostNamedOf<string>('Value', 'k2');
    maxBusObj(lBus).PostNamedOf<string>('value', 'K3');
    CheckEquals(2, lMailbox.PendingCount);
    CheckEquals(2, lMailbox.PumpAll);
    CheckEquals('K3k2', lValues);
  finally
    lSub.Unsubscribe;
  end;
end;

procedure TTestMailboxIdentity.SeparateBusesKeepBothSlots;
var
  b1, b2: ImaxBus;
  s1, s2: ImaxSubscription;
  x, y: Integer;
  lMailbox: ImaxMailbox;
begin
  x := 0;
  y := 0;
  b1 := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  b2 := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lMailbox := TmaxMailbox.Create;
  s1 := maxBusObj(b1).SubscribeIn<Integer>(lMailbox,
    procedure(const aValue: Integer)
    begin
      x := aValue;
    end, EmptyIntegerKey);
  s2 := maxBusObj(b2).SubscribeIn<Integer>(lMailbox,
    procedure(const aValue: Integer)
    begin
      y := aValue;
    end, EmptyIntegerKey);
  try
    maxBusObj(b1).Post<Integer>(11);
    maxBusObj(b2).Post<Integer>(22);
    CheckEquals(2, lMailbox.PendingCount);
    CheckEquals(2, lMailbox.PumpAll);
    CheckEquals(11, x);
    CheckEquals(22, y);
  finally
    s1.Unsubscribe;
    s2.Unsubscribe;
  end;
end;

procedure TTestMailboxIdentity.ClearOnlyPurgesOwner;
var
  b1, b2: ImaxBus;
  s1, s2: ImaxSubscription;
  x, y: Integer;
  lMailbox: ImaxMailbox;
begin
  x := 0;
  y := 0;
  b1 := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  b2 := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lMailbox := TmaxMailbox.Create;
  s1 := maxBusObj(b1).SubscribeNamedOfIn<Integer>('value', lMailbox,
    procedure(const aValue: Integer)
    begin
      x := aValue;
    end, EmptyIntegerKey);
  s2 := maxBusObj(b2).SubscribeNamedOfIn<Integer>('value', lMailbox,
    procedure(const aValue: Integer)
    begin
      y := aValue;
    end, EmptyIntegerKey);
  try
    maxBusObj(b1).PostNamedOf<Integer>('value', 11);
    maxBusObj(b2).PostNamedOf<Integer>('value', 22);
    maxBusObj(b1).PostNamedOf<Integer>('value', 33);
    CheckEquals(2, lMailbox.PendingCount);
    b2.Clear;
    CheckEquals(1, lMailbox.PumpAll);
    CheckEquals(33, x);
    CheckEquals(0, y);
  finally
    s1.Unsubscribe;
    s2.Unsubscribe;
  end;
end;

function SingleSlotMailbox: ImaxMailbox;
var
  lPolicy: TmaxMailboxPolicy;
begin
  lPolicy := Default(TmaxMailboxPolicy);
  lPolicy.MaxDepth := 1;
  Result := TmaxMailbox.Create(lPolicy);
end;

procedure TTestMailboxIdentity.ForeignSlotCannotBypassCapacity;
var
  b1, b2: ImaxBus;
  s1, s2: ImaxSubscription;
  x, y: Integer;
  lMailbox: ImaxMailbox;
begin
  x := 0;
  y := 0;
  b1 := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  b2 := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lMailbox := SingleSlotMailbox;
  s1 := maxBusObj(b1).SubscribeGuidOfIn<IIntEvent>(lMailbox,
    procedure(const aValue: IIntEvent)
    begin
      x := aValue.GetValue;
    end, EmptyEventKey);
  s2 := maxBusObj(b2).SubscribeGuidOfIn<IIntEvent>(lMailbox,
    procedure(const aValue: IIntEvent)
    begin
      y := aValue.GetValue;
    end, EmptyEventKey);
  try
    maxBusObj(b1).PostGuidOf<IIntEvent>(TIntEvent.Create(11));
    Check(not maxBusObj(b2).TryPostGuidOf<IIntEvent>(TIntEvent.Create(22)), 'Foreign slot reused');
    CheckEquals(1, lMailbox.PumpAll);
    CheckEquals(11, x);
    CheckEquals(0, y);
  finally
    s1.Unsubscribe;
    s2.Unsubscribe;
  end;
end;

procedure TTestMailboxIdentity.PumpSkipsInactiveWork;
var
  lBus: ImaxBus;
  lHits: Integer;
  lMailbox: ImaxMailbox;
  lSub: ImaxSubscription;
begin
  lHits := 0;
  lMailbox := TmaxMailbox.Create;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lSub := maxBusObj(lBus).SubscribeIn<Integer>(lMailbox,
    procedure(const aValue: Integer)
    begin
      Inc(lHits, 10);
    end);
  maxBusObj(lBus).Post<Integer>(1);
  Check(lMailbox.TryPost(
    procedure
    begin
      Inc(lHits);
    end));
  lSub.Unsubscribe;
  Check(lMailbox.PumpOne(1000), 'Live work remained behind a cancelled item');
  CheckEquals(1, lHits);
  CheckEquals(0, lMailbox.PendingCount);
end;

type
  TClosingMailbox = class(TmaxMailbox)
  public
    Bus: ImaxBus;
    Remaining: PInteger;
    destructor Destroy; override;
  end;

destructor TClosingMailbox.Destroy;
begin
  // At this point no owner can grant another reference to us.
  RunTestWorker(
    procedure
    begin
      Bus.Clear;
    end);
  Remaining^ := PendingCount;
  inherited;
end;

procedure QueueAndRelease(const aBus: ImaxBus; var aRemaining: Integer);
var
  lClosing: TClosingMailbox;
  lMailbox: ImaxMailbox;
  lSub: ImaxSubscription;
begin
  lClosing := TClosingMailbox.Create;
  lClosing.Bus := aBus;
  lClosing.Remaining := @aRemaining;
  lMailbox := lClosing;
  lSub := maxBusObj(aBus).SubscribeIn<Integer>(lMailbox,
    procedure(const aValue: Integer)
    begin
      raise Exception.Create('An inactive item was invoked');
    end);
  maxBusObj(aBus).Post<Integer>(1);
  lSub.Unsubscribe;
end;

procedure TTestMailboxIdentity.ClearSkipsDyingMailbox;
var
  lBus: ImaxBus;
  lRemaining: Integer;
begin
  lRemaining := -1;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  QueueAndRelease(lBus, lRemaining);
  CheckEquals(1, lRemaining, 'Clear took a reference during destruction');
  lBus.Clear;
end;

procedure TTestMailboxIdentity.ClearDuringSelectionKeepsDirectWork;
var
  lBus: ImaxBus;
  lHits: Integer;
  lMailbox: ImaxMailbox;
  lPolicy: TmaxMailboxPolicy;
  lSub: ImaxSubscription;
begin
  lHits := 0;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lPolicy := Default(TmaxMailboxPolicy);
  lPolicy.MaxDepth := 1;
  lPolicy.Overflow := MailboxDropOldest;
  lMailbox := TmaxMailbox.Create(lPolicy);
  lSub := maxBusObj(lBus).SubscribeIn<Integer>(lMailbox,
    procedure(const aValue: Integer)
    begin
      Inc(lHits, 10);
    end,
    function(const aValue: Integer): string
    begin
      lBus.Clear;
      Check(lMailbox.TryPost(
        procedure
        begin
          Inc(lHits);
        end));
      Result := '';
    end);
  try
    maxBusObj(lBus).Post<Integer>(1);
    CheckEquals(1, lMailbox.PumpAll, 'A stale admission evicted a later direct post');
    CheckEquals(1, lHits);
  finally
    lSub.Unsubscribe;
  end;
end;

procedure TTestMailboxIdentity.ClearReleasesMailboxProducer;
var
  lBus: ImaxBus;
  lGate: TTestGate;
  lMailbox: ImaxMailbox;
  lPolicy: TmaxMailboxPolicy;
  lSub: ImaxSubscription;
  lThread: TThread;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lPolicy := Default(TmaxMailboxPolicy);
  lPolicy.MaxDepth := 1;
  lPolicy.Overflow := MailboxBlock;
  lMailbox := TmaxMailbox.Create(lPolicy);
  Check(lMailbox.TryPost(
    procedure
    begin
    end));
  lGate := TTestGate.Create;
  lThread := BlockedPoster(lBus, lGate);
  lSub := maxBusObj(lBus).SubscribeIn<Integer>(lMailbox,
    procedure(const aValue: Integer)
    begin
      raise Exception.Create('Cleared handler ran');
    end,
    function(const aValue: Integer): string
    begin
      lGate.Release.SetEvent;
      Result := '';
    end);
  try
    lThread.Start;
    Check(lGate.Release.WaitFor(15000) = wrSignaled, 'Poster did not reach the mailbox');
    Check(lGate.Done.WaitFor(50) = wrTimeout, 'Producer did not wait for capacity');
    lBus.Clear;
    Check(lGate.Done.WaitFor(5000) = wrSignaled, 'Cleared post still waiting for a direct slot');
    Check(lThread.FatalException = nil);
    CheckEquals(1, lMailbox.PumpAll);
    CheckEquals(0, maxBusObj(lBus).GetStatsFor<Integer>.DroppedTotal);
  finally
    lMailbox.Close;
    lThread.Free;
    lSub.Unsubscribe;
    lGate.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestMailboxIdentity);

end.
