unit MaxEventNexus.LongDelay.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.DeferredReset.Tests, MaxEventNexus.Scheduler.Tests, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestLongDelay = class(TmaxTestCase)
  published
    procedure AdapterCeilBoundaries;
    procedure PublicDelayBeyondSingleInterval;
    procedure CancelBetweenIntervals;
  end;

implementation

procedure TTestLongDelay.AdapterCeilBoundaries;
const
  cInputs: array[0..6] of Integer = (-1, 0, 1, 999, 1001, High(Integer) - 999, High(Integer));
  cExpected: array[0..6] of Integer = (0, 0, 1, 1, 2, 2147483, 2147484);
var
  i: Integer;
begin
  for i := Low(cInputs) to High(cInputs) do
  begin
    CheckEquals(cExpected[i], TTestableMaxAsyncScheduler.DelayUsToDelayMsForTest(cInputs[i]));
    CheckEquals(cExpected[i], TTestableRawThreadScheduler.DelayUsToDelayMsForTest(cInputs[i]));
    CheckEquals(cExpected[i], TTestableTTaskScheduler.DelayUsToDelayMsForTest(cInputs[i]));
  end;
end;

procedure TTestLongDelay.PublicDelayBeyondSingleInterval;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lHandle: ImaxDelayedPost;
  lSub: ImaxSubscription;
  lHits: Integer;
begin
  lHits := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lSub := lBus.SubscribeNamed('late',
    procedure
    begin
      Inc(lHits);
    end);
  lHandle := lBus.PostDelayedNamed('late', 2147484);
  CheckEquals(2147483000, lHeld.LastDelayUs);
  lHeld.Step;
  CheckEquals(1000, lHeld.LastDelayUs);
  CheckEquals(0, lHits);
  Check(lHandle.IsPending);
  CheckEquals(1, lHeld.Queue.Count);
  lHeld.Step;
  CheckEquals(1, lHits);
  Check(not lHandle.IsPending);
  lSub.Unsubscribe;
end;

procedure TTestLongDelay.CancelBetweenIntervals;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lHandle: ImaxDelayedPost;
  lSub: ImaxSubscription;
  lHits: Integer;
begin
  lHits := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lSub := lBus.SubscribeNamed('long',
    procedure
    begin
      Inc(lHits);
    end);
  lHandle := lBus.PostDelayedNamed('long', High(Cardinal));
  lHeld.Step;
  Check(lHandle.Cancel);
  lHeld.Drain;
  CheckEquals(0, lHits);
  lHandle := lBus.PostDelayedNamed('long', High(Cardinal));
  lHeld.Step;
  Check(lHandle.IsPending);
  lBus.Clear;
  lHeld.Drain;
  Check(not lHandle.IsPending);
  CheckEquals(0, lHits);
  Check(not lSub.IsActive);
end;

initialization
  TDUnitX.RegisterTestFixture(TTestLongDelay);

end.
