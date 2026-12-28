unit MaxEventNexus.PlatformLifetime.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestPlatformLifetime = class(TmaxTestCase)
  published
    procedure LiveWeakTarget;
    procedure DestroyedWeakTarget;
  end;

implementation

procedure TTestPlatformLifetime.LiveWeakTarget;
var
  lBus: ImaxBus;
  lSub: ImaxSubscription;
  lTarget: TWeakTargetProbe;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lTarget := TWeakTargetProbe.Create;
  TWeakTargetProbe.HitsInt := 0;
  try
    lSub := maxBusObj(lBus).Subscribe<Integer>(lTarget.OnInt);
    maxBusObj(lBus).Post<Integer>(7);
    CheckEquals(1, TWeakTargetProbe.HitsInt);
    Check(lSub.IsActive);
    Check(lSub.WaitAndUnsubscribe(0));
  finally
    lTarget.Free;
  end;
end;

procedure TTestPlatformLifetime.DestroyedWeakTarget;
var
  lBus: ImaxBus;
  lSub: ImaxSubscription;
  lTarget: TWeakTargetProbe;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lTarget := TWeakTargetProbe.Create;
  TWeakTargetProbe.HitsInt := 0;
  try
    lSub := maxBusObj(lBus).Subscribe<Integer>(lTarget.OnInt);
  finally
    lTarget.Free;
  end;
  maxBusObj(lBus).Post<Integer>(8);
  Check(not lSub.IsActive);
  CheckEquals(0, TWeakTargetProbe.HitsInt);
end;

initialization
  TDUnitX.RegisterTestFixture(TTestPlatformLifetime);

end.
