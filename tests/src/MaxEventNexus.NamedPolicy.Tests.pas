unit MaxEventNexus.NamedPolicy.Tests;

interface

uses
  System.Classes, System.Diagnostics, System.Generics.Collections, System.Rtti, System.SyncObjs, System.SysUtils,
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
    procedure ConcurrentPresetsHonorNamePriority;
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

procedure TTestNamedPolicy.ConcurrentPresetsHonorNamePriority;
var
  lBus: ImaxBus;
  lContext: TRttiContext;
  lLock: TObject;
  lWatch: TStopwatch;
  lSub: ImaxSubscription;
  lThread: TThread;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lSub := maxBusObj(lBus).SubscribeNamedOf<Integer>('Route',
    procedure(const aValue: Integer)
    begin
    end);
  lContext := TRttiContext.Create;
  try
    lLock := lContext.GetType(TmaxBus).GetField('fTypedLock').GetValue(maxBusObj(lBus)).AsObject;
  finally
    lContext.Free;
  end;
  lThread := NewTestWorker(
    procedure
    begin
      maxBusObj(lBus).SetQueuePresetForType(TypeInfo(Integer), TmaxQueuePreset.State);
    end);
  try
    // Pause propagation after the type preset is visible but before it reaches Route.
    TMonitor.Enter(lLock);
    try
      lThread.Start;
      lWatch := TStopwatch.StartNew;
      while maxBusObj(lBus).GetPolicyFor<Integer>.MaxDepth <> 256 do
      begin
        Check(lWatch.ElapsedMilliseconds < 15000, 'Type preset was not published');
        TThread.Sleep(1);
      end;
      maxBusObj(lBus).SetQueuePresetNamed('ROUTE', TmaxQueuePreset.ControlPlane);
    finally
      TMonitor.Exit(lLock);
    end;
    lThread.WaitFor;
    Check(lThread.FatalException = nil);
    Check(lSub.IsActive);
    CheckAdmission(lBus);
  finally
    lThread.Free;
    lBus.Clear;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestNamedPolicy);

end.
