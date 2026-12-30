unit MaxEventNexus.EventLifetime.Tests;

interface

uses
  System.Classes, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  MaxEventNexus.DeferredReset.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestEventLifetime = class(TmaxTestCase)
  published
    procedure MailboxOutlivesTheBus;
    procedure ClearedSubscriberGetsNoMailboxItem;
    procedure ClearedNamedSubscriberGetsNoMailboxItem;
    procedure CoalescedEventReachesItsOwnReceivers;
    procedure StickyEventLeavesOutsideTheTopicLock;
    procedure CoalescedEventLeavesOutsideTheLock;
  end;

implementation

const
  cWaitMs = 5000;
  cName = 'lifetime';

type
  // Reports whether another thread can use the bus while this event goes away.
  TProbingEvent = class(TInterfacedObject)
  private
    fProbe: TProc;
    fGate: TTestGate;
  public
    constructor Create(aGate: TTestGate; const aProbe: TProc);
    destructor Destroy; override;
  end;

constructor TProbingEvent.Create(aGate: TTestGate; const aProbe: TProc);
begin
  inherited Create;
  fGate := aGate;
  fProbe := aProbe;
end;

destructor TProbingEvent.Destroy;
var
  lGate: TTestGate;
  lProbe: TProc;
  lWorker: TThread;
begin
  lGate := fGate;
  lProbe := fProbe;
  lWorker := TThread.CreateAnonymousThread(
    procedure
    begin
      lProbe();
      lGate.Started.SetEvent;
      lGate.Release.WaitFor(cWaitMs * 2);
      lGate.Done.SetEvent;
    end);
  lWorker.Start;
  if lGate.Started.WaitFor(cWaitMs) <> wrSignaled then
    lGate.Release.SetEvent;
  inherited;
end;

// The bus holds the only reference when this returns.
procedure PostProbing(const aBus: ImaxBus; aGate: TTestGate; const aProbe: TProc);
begin
  maxBusObj(aBus).Post<IInterface>(TProbingEvent.Create(aGate, aProbe));
end;

procedure IgnoreEvent(const aValue: IInterface);
begin
  // These tests watch the release of the event, not its delivery.
end;

function SameKey(const aValue: IInterface): string;
begin
  Result := 'same';
end;

function SameIntegerKey(const aValue: Integer): string;
begin
  Result := 'same';
end;

procedure TTestEventLifetime.MailboxOutlivesTheBus;
var
  lBus: ImaxBus;
  lHits: Integer;
  lMailbox: ImaxMailbox;
  lSubs: array[1..2] of ImaxSubscription;
begin
  lHits := 0;
  lMailbox := TmaxMailbox.Create;
  lBus := TmaxBus.Create(THeldScheduler.Create);
  maxBusObj(lBus).EnableSticky<Integer>(True);
  maxBusObj(lBus).EnableStickyNamed(cName, True);
  maxBusObj(lBus).Post<Integer>(1);
  lBus.PostNamed(cName);
  lSubs[1] := maxBusObj(lBus).SubscribeIn<Integer>(lMailbox,
    procedure(const aValue: Integer)
    begin
      Inc(lHits);
    end);
  lSubs[2] := maxBusObj(lBus).SubscribeNamedIn(cName, lMailbox,
    procedure
    begin
      Inc(lHits);
    end);
  CheckEquals(2, lMailbox.PendingCount);
  lSubs[1] := nil;
  lSubs[2] := nil;
  lBus := nil;
  lMailbox.PumpAll;
  CheckEquals(0, lHits, 'A released bus must not call its subscribers');
  CheckEquals(0, lMailbox.PendingCount);
end;

procedure TTestEventLifetime.ClearedSubscriberGetsNoMailboxItem;
var
  lBus: ImaxBus;
  lFirst, lSecond: ImaxSubscription;
  lMailbox: ImaxMailbox;
begin
  lMailbox := TmaxMailbox.Create;
  lBus := TmaxBus.Create(THeldScheduler.Create);
  // The list of the running post still names the second subscriber after Clear.
  lFirst := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      lBus.Clear;
    end);
  lSecond := maxBusObj(lBus).SubscribeIn<Integer>(lMailbox,
    procedure(const aValue: Integer)
    begin
    end);
  maxBusObj(lBus).Post<Integer>(1);
  CheckEquals(0, lMailbox.PendingCount, 'Clear must leave no work behind');
  Check(not lFirst.IsActive and not lSecond.IsActive);
end;

procedure TTestEventLifetime.ClearedNamedSubscriberGetsNoMailboxItem;
var
  lBus: ImaxBus;
  lFirst, lSecond: ImaxSubscription;
  lMailbox: ImaxMailbox;
begin
  lMailbox := TmaxMailbox.Create;
  lBus := TmaxBus.Create(THeldScheduler.Create);
  lFirst := lBus.SubscribeNamed(cName,
    procedure
    begin
      lBus.Clear;
    end);
  lSecond := maxBusObj(lBus).SubscribeNamedIn(cName, lMailbox,
    procedure
    begin
    end);
  lBus.PostNamed(cName);
  CheckEquals(0, lMailbox.PendingCount, 'Clear must leave no work behind');
  Check(not lFirst.IsActive and not lSecond.IsActive);
end;

procedure TTestEventLifetime.CoalescedEventReachesItsOwnReceivers;
var
  lBus: ImaxBus;
  lFirst, lSecond: string;
  lHeld: THeldScheduler;
  lSubs: array[1..2] of ImaxSubscription;
begin
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  maxBusObj(lBus).EnableSticky<Integer>(True);
  maxBusObj(lBus).EnableCoalesceOf<Integer>(SameIntegerKey, 1000);
  lSubs[1] := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      lFirst := lFirst + IntToStr(aValue);
    end);
  maxBusObj(lBus).Post<Integer>(1);
  lSubs[2] := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      lSecond := lSecond + IntToStr(aValue);
    end);
  CheckEquals('1', lSecond, 'The late subscriber needs the retained event');
  maxBusObj(lBus).Post<Integer>(2);
  lHeld.Drain;
  CheckEquals('2', lFirst);
  CheckEquals('12', lSecond, 'The late subscriber missed an event of the open window');
  Check(lSubs[1].IsActive and lSubs[2].IsActive);
end;

procedure TTestEventLifetime.StickyEventLeavesOutsideTheTopicLock;
var
  lBus: ImaxBus;
  lGate: TTestGate;
  lSub: ImaxSubscription;
begin
  lGate := TTestGate.Create;
  try
    lBus := TmaxBus.Create(THeldScheduler.Create);
    maxBusObj(lBus).EnableSticky<IInterface>(True);
    PostProbing(lBus, lGate,
      procedure
      begin
        lSub := maxBusObj(lBus).Subscribe<IInterface>(IgnoreEvent);
      end);
    maxBusObj(lBus).Post<IInterface>(nil);
    Check(not (lGate.Release.WaitFor(0) = wrSignaled), 'The old event left under the topic lock');
    lGate.Release.SetEvent;
    Check(lGate.Done.WaitFor(cWaitMs) = wrSignaled);
    Check(lSub.IsActive);
  finally
    lGate.Free;
  end;
end;

procedure TTestEventLifetime.CoalescedEventLeavesOutsideTheLock;
var
  lBus: ImaxBus;
  lGate: TTestGate;
  lHeld: THeldScheduler;
  lSub: ImaxSubscription;
begin
  lGate := TTestGate.Create;
  try
    lHeld := THeldScheduler.Create;
    lBus := TmaxBus.Create(lHeld);
    maxBusObj(lBus).EnableCoalesceOf<IInterface>(SameKey, 1000);
    lSub := maxBusObj(lBus).Subscribe<IInterface>(IgnoreEvent);
    PostProbing(lBus, lGate,
      procedure
      begin
        maxBusObj(lBus).Post<IInterface>(nil);
      end);
    maxBusObj(lBus).Post<IInterface>(nil);
    Check(not (lGate.Release.WaitFor(0) = wrSignaled), 'The replaced event left under the pending lock');
    lGate.Release.SetEvent;
    Check(lGate.Done.WaitFor(cWaitMs) = wrSignaled);
    lHeld.Drain;
    Check(lSub.IsActive);
  finally
    lGate.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestEventLifetime);

end.
