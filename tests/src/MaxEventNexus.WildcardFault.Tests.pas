unit MaxEventNexus.WildcardFault.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.DeferredReset.Tests, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestWildcardFault = class(TmaxTestCase)
  published
    procedure ScheduledFaultKeepsExactReceiver;
  end;

implementation

procedure TTestWildcardFault.ScheduledFaultKeepsExactReceiver;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lExact, lWildcard: ImaxSubscription;
  lExactHits, lWildHits: Integer;
  lStats: TmaxTopicStats;
begin
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lExactHits := 0;
  lWildHits := 0;
  lExact := lBus.SubscribeNamed('fault.one',
    procedure
    begin
      Inc(lExactHits);
    end);
  lWildcard := maxBusObj(lBus).SubscribeNamedWildcard('fault.*',
    procedure
    begin
      Inc(lWildHits);
      raise EAccessViolation.Create('synthetic fault');
    end, Async);
  lBus.PostNamed('fault.one');
  CheckEquals(1, lHeld.Queue.Count);
  lHeld.Drain;
  lBus.PostNamed('fault.one');
  lHeld.Drain;
  CheckEquals(2, lExactHits);
  CheckEquals(1, lWildHits);
  Check(lExact.IsActive);
  Check(not lWildcard.IsActive);
  lStats := maxBusObj(lBus).GetStatsNamed('fault.one');
  CheckEquals(1, lStats.ExceptionsTotal);
  CheckEquals(2, lStats.DeliveredTotal);
  lExact.Unsubscribe;
  lWildcard.Unsubscribe;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestWildcardFault);

end.
