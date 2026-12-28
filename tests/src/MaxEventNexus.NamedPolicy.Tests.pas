unit MaxEventNexus.NamedPolicy.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestNamedPolicy = class(TmaxTestCase)
  private
    procedure CheckAdmission(const aBus: ImaxBus);
  published
    procedure FirstCreationUsesCurrentPolicy;
    procedure ClearKeepsExplicitPolicy;
  end;

implementation

function BoundedPolicy: TmaxQueuePolicy;
begin
  Result := Default(TmaxQueuePolicy);
  Result.MaxDepth := 1;
  Result.Overflow := DropNewest;
end;

procedure TTestNamedPolicy.CheckAdmission(const aBus: ImaxBus);
var
  lSub: ImaxSubscription;
  lOrder: Integer;
  lFirst, lSecond: Boolean;
begin
  lOrder := 0;
  lFirst := False;
  lSecond := True;
  lSub := maxBusObj(aBus).SubscribeNamedOf<Integer>('Route',
    procedure(const aValue: Integer)
    begin
      lOrder := lOrder * 10 + aValue;
      if aValue = 1 then
      begin
        lFirst := maxBusObj(aBus).TryPostNamedOf<Integer>('route', 2);
        lSecond := maxBusObj(aBus).TryPostNamedOf<Integer>('ROUTE', 3);
      end;
    end);
  try
    maxBusObj(aBus).PostNamedOf<Integer>('ROUTE', 1);
    Check(lFirst);
    Check(not lSecond, 'The first payload topic missed the named limit');
    CheckEquals(12, lOrder);
  finally
    lSub.Unsubscribe;
  end;
end;

procedure TTestNamedPolicy.FirstCreationUsesCurrentPolicy;
var
  lBus: ImaxBus;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  maxBusObj(lBus).SetQueuePresetNamed('route', TmaxQueuePreset.State);
  maxBusObj(lBus).SetPolicyNamed('ROUTE', BoundedPolicy);
  CheckAdmission(lBus);
end;

procedure TTestNamedPolicy.ClearKeepsExplicitPolicy;
var
  lBus: ImaxBus;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  maxBusObj(lBus).SetPolicyNamed('roUTE', BoundedPolicy);
  CheckAdmission(lBus);
  maxBusObj(lBus).SetQueuePresetForType(TypeInfo(Integer), TmaxQueuePreset.Action);
  lBus.Clear;
  CheckAdmission(lBus);
end;

initialization
  TDUnitX.RegisterTestFixture(TTestNamedPolicy);

end.
