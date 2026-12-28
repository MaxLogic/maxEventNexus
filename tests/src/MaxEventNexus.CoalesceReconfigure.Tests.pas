unit MaxEventNexus.CoalesceReconfigure.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.DeferredReset.Tests, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestCoalesceReconfigure = class(TmaxTestCase)
  private
    procedure CheckChange(aNewSelector, aReverse: Boolean);
  published
    procedure ReconfigureInsideSelector;
    procedure WindowChangeRearms;
    procedure SelectorChangeIsolatesKeys;
    procedure StaleFlushCannotStarve;
  end;

implementation

procedure TTestCoalesceReconfigure.CheckChange(aNewSelector, aReverse: Boolean);
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lSub: ImaxSubscription;
  lKey: TmaxKeyFunc<Integer>;
  lOld: TmaxProc;
  lHits, lLast: Integer;
begin
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lHits := 0;
  lLast := 0;
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      Inc(lHits);
      lLast := aValue;
    end);
  lKey := function(const aValue: Integer): string
    begin
      Result := 'old';
    end;
  maxBusObj(lBus).EnableCoalesceOf<Integer>(lKey, 1000);
  maxBusObj(lBus).Post<Integer>(1);
  lOld := lHeld.Queue.Dequeue();
  if aNewSelector then
    lKey := function(const aValue: Integer): string
      begin
        Result := 'new';
      end;
  maxBusObj(lBus).EnableCoalesceOf<Integer>(lKey, 2000);
  maxBusObj(lBus).Post<Integer>(2);
  maxBusObj(lBus).Post<Integer>(3);
  CheckEquals(1, lHeld.Queue.Count);
  CheckEquals(2000, lHeld.LastDelayUs);
  if not aReverse then
    lOld();
  CheckEquals(0, lHits);
  lHeld.Step;
  if aReverse then
    lOld();
  CheckEquals(1, lHits);
  CheckEquals(3, lLast);
  maxBusObj(lBus).Post<Integer>(4);
  lHeld.Drain;
  CheckEquals(2, lHits);
  CheckEquals(4, lLast);
  maxBusObj(lBus).Post<Integer>(5);
  maxBusObj(lBus).EnableCoalesceOf<Integer>(nil);
  lHeld.Drain;
  CheckEquals(2, lHits);
  lSub.Unsubscribe;
end;

procedure TTestCoalesceReconfigure.WindowChangeRearms;
begin
  CheckChange(False, False);
end;

procedure TTestCoalesceReconfigure.SelectorChangeIsolatesKeys;
begin
  CheckChange(True, False);
end;

procedure TTestCoalesceReconfigure.StaleFlushCannotStarve;
begin
  CheckChange(True, True);
end;

procedure TTestCoalesceReconfigure.ReconfigureInsideSelector;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lSub: ImaxSubscription;
  lHits: Integer;
  lNewKey: TmaxKeyFunc<Integer>;
begin
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lHits := 0;
  lSub := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      Inc(lHits, aValue);
    end);
  lNewKey := function(const aValue: Integer): string
    begin
      Result := 'new';
    end;
  maxBusObj(lBus).EnableCoalesceOf<Integer>(
    function(const aValue: Integer): string
    begin
      maxBusObj(lBus).EnableCoalesceOf<Integer>(lNewKey, 2000);
      Result := 'old';
    end, 1000);
  maxBusObj(lBus).Post<Integer>(1);
  CheckEquals(0, lHeld.Queue.Count);
  maxBusObj(lBus).Post<Integer>(2);
  lHeld.Drain;
  CheckEquals(2, lHits);
  lSub.Unsubscribe;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestCoalesceReconfigure);

end.
