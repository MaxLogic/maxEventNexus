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
    procedure MailboxOwnerAndDiagnostics;
    procedure LiveWeakTarget;
    procedure DestroyedWeakTarget;
  end;

implementation

procedure TTestPlatformLifetime.MailboxOwnerAndDiagnostics;
var
  lMailbox: ImaxMailbox;
  lWorkerIsOwner: Boolean;
  lDescription: string;
  lHits: Integer;
begin
  lMailbox := TmaxMailbox.Create;
  Check(lMailbox.IsCurrent);
  lWorkerIsOwner := True;
  lHits := 0;
  RunTestWorker(
    procedure
    begin
      lWorkerIsOwner := lMailbox.IsCurrent;
      if not lMailbox.TryPost(
        procedure
        begin
          Inc(lHits);
        end) then
        raise Exception.Create('Mailbox rejected the worker post');
      lDescription := lMailbox.Describe;
    end);
  Check(not lWorkerIsOwner);
  Check(lDescription.Contains('ownerTid=' + UIntToStr(TThread.CurrentThread.ThreadID)));
  Check(lDescription.Contains('pending=1'));
  Check(lDescription.Contains('closed=False'));
  CheckEquals(0, lHits);
  CheckEquals(1, lMailbox.PumpAll);
  CheckEquals(1, lHits);
  lMailbox.Close(True);
  Check(lMailbox.Describe.Contains('pending=0'));
  Check(lMailbox.Describe.Contains('closed=True'));
end;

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
