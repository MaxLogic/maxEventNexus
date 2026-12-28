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
    procedure SeparateBusesKeepBothSlots;
    procedure ClearOnlyPurgesOwner;
    procedure ForeignSlotCannotBypassCapacity;
  end;

implementation

procedure TTestMailboxIdentity.SeparateBusesKeepBothSlots;
var
  b1, b2: ImaxBus;
  s1, s2: ImaxSubscription;
  x, y: Integer;
  lMailbox: ImaxMailbox;
  lKey: TmaxKeyFunc<Integer>;
begin
  x := 0;
  y := 0;
  b1 := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  b2 := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lMailbox := TmaxMailbox.Create;
  lKey := function(const aValue: Integer): string
    begin
      Result := '';
    end;
  s1 := maxBusObj(b1).SubscribeIn<Integer>(lMailbox,
    procedure(const aValue: Integer)
    begin
      x := aValue;
    end, lKey);
  s2 := maxBusObj(b2).SubscribeIn<Integer>(lMailbox,
    procedure(const aValue: Integer)
    begin
      y := aValue;
    end, lKey);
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
  lKey: TmaxKeyFunc<Integer>;
begin
  x := 0;
  y := 0;
  b1 := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  b2 := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lMailbox := TmaxMailbox.Create;
  lKey := function(const aValue: Integer): string
    begin
      Result := '';
    end;
  s1 := maxBusObj(b1).SubscribeNamedOfIn<Integer>('value', lMailbox,
    procedure(const aValue: Integer)
    begin
      x := aValue;
    end, lKey);
  s2 := maxBusObj(b2).SubscribeNamedOfIn<Integer>('value', lMailbox,
    procedure(const aValue: Integer)
    begin
      y := aValue;
    end, lKey);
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

procedure TTestMailboxIdentity.ForeignSlotCannotBypassCapacity;
var
  b1, b2: ImaxBus;
  s1, s2: ImaxSubscription;
  x, y: Integer;
  lMailbox: ImaxMailbox;
  lKey: TmaxKeyFunc<IIntEvent>;
  lPolicy: TmaxMailboxPolicy;
  lAccepted: Boolean;
begin
  x := 0;
  y := 0;
  b1 := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  b2 := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lPolicy := Default(TmaxMailboxPolicy);
  lPolicy.MaxDepth := 1;
  lMailbox := TmaxMailbox.Create(lPolicy);
  lKey := function(const aValue: IIntEvent): string
    begin
      Result := '';
    end;
  s1 := maxBusObj(b1).SubscribeGuidOfIn<IIntEvent>(lMailbox,
    procedure(const aValue: IIntEvent)
    begin
      x := aValue.GetValue;
    end, lKey);
  s2 := maxBusObj(b2).SubscribeGuidOfIn<IIntEvent>(lMailbox,
    procedure(const aValue: IIntEvent)
    begin
      y := aValue.GetValue;
    end, lKey);
  try
    maxBusObj(b1).PostGuidOf<IIntEvent>(TIntEvent.Create(11));
    lAccepted := maxBusObj(b2).TryPostGuidOf<IIntEvent>(TIntEvent.Create(22));
    Check(not lAccepted, 'Foreign slot reused');
    CheckEquals(1, lMailbox.PumpAll);
    CheckEquals(11, x);
    CheckEquals(0, y);
  finally
    s1.Unsubscribe;
    s2.Unsubscribe;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestMailboxIdentity);

end.
