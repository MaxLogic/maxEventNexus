unit MaxEventNexus.AutoAdmission.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.DeferredReset.Tests, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestAutoAdmission = class(TmaxTestCase)
  published
    procedure AutoOnlyUsesWindow;
    procedure MixedReceiversShareAdmission;
    procedure MixedFailuresAggregate;
  end;

implementation

type
  TAutoProbe = class
  public
    Order, NamedValue, GuidValue: Integer;
    Fail: Boolean;
    [maxSubscribe]
    procedure Receive(const aValue: Integer);
    [maxSubscribe('auto.admission')]
    procedure ReceiveName(const aValue: Integer);
    [maxSubscribe]
    procedure ReceiveGuid(const aValue: IIntEvent);
  end;

procedure TAutoProbe.Receive(const aValue: Integer);
begin
  Order := Order * 10 + aValue;
  if Fail then
    raise Exception.Create('attributed');
end;

procedure TAutoProbe.ReceiveName(const aValue: Integer);
begin
  NamedValue := aValue;
end;

procedure TAutoProbe.ReceiveGuid(const aValue: IIntEvent);
begin
  GuidValue := aValue.GetValue;
end;

procedure TTestAutoAdmission.AutoOnlyUsesWindow;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lPrevious: IEventNexusScheduler;
  lTarget: TAutoProbe;
  lKey: TmaxKeyFunc<Integer>;
begin
  lBus := maxBus;
  lBus.Clear;
  lPrevious := maxGetAsyncScheduler;
  lHeld := THeldScheduler.Create;
  lTarget := TAutoProbe.Create;
  try
    maxSetAsyncScheduler(lHeld);
    AutoSubscribe(lTarget);
    lKey := function(const aValue: Integer): string
      begin
        Result := 'one';
      end;
    maxBusObj(lBus).EnableCoalesceOf<Integer>(lKey, 1000);
    maxBusObj(lBus).EnableCoalesceNamedOf<Integer>('auto.admission', lKey, 1000);
    maxBusObj(lBus).EnableCoalesceGuidOf<IIntEvent>(
      function(const aValue: IIntEvent): string
      begin
        Result := 'one';
      end, 1000);
    maxBusObj(lBus).Post<Integer>(1);
    CheckEquals(Ord(Coalesced), Ord(maxBusObj(lBus).PostResult<Integer>(2)));
    maxBusObj(lBus).PostNamedOf<Integer>('auto.admission', 3);
    maxBusObj(lBus).PostNamedOf<Integer>('auto.admission', 4);
    maxBusObj(lBus).PostGuidOf<IIntEvent>(TIntEvent.Create(5));
    maxBusObj(lBus).PostGuidOf<IIntEvent>(TIntEvent.Create(6));
    CheckEquals(0, lTarget.Order + lTarget.NamedValue + lTarget.GuidValue);
    CheckEquals(3, lHeld.Queue.Count);
    lHeld.Drain;
    CheckEquals(2, lTarget.Order);
    CheckEquals(4, lTarget.NamedValue);
    CheckEquals(6, lTarget.GuidValue);
  finally
    maxBusObj(lBus).EnableCoalesceOf<Integer>(nil);
    maxBusObj(lBus).EnableCoalesceNamedOf<Integer>('auto.admission', nil);
    maxBusObj(lBus).EnableCoalesceGuidOf<IIntEvent>(nil);
    AutoUnsubscribe(lTarget);
    lTarget.Free;
    maxSetAsyncScheduler(lPrevious);
    lBus.Clear;
  end;
end;

procedure TTestAutoAdmission.MixedReceiversShareAdmission;
var
  lBus: ImaxBus;
  lTarget: TAutoProbe;
  lPolicy, lPrevious: TmaxQueuePolicy;
  lManual: ImaxSubscription;
  lOrder: Integer;
  lRejected: Boolean;
begin
  lBus := maxBus;
  lBus.Clear;
  lTarget := TAutoProbe.Create;
  lPrevious := maxBusObj(lBus).GetPolicyFor<Integer>;
  lOrder := 0;
  lRejected := False;
  try
    AutoSubscribe(lTarget);
    lPolicy := Default(TmaxQueuePolicy);
    lPolicy.MaxDepth := 1;
    lPolicy.Overflow := DropNewest;
    maxBusObj(lBus).SetPolicyFor<Integer>(lPolicy);
    lManual := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        lOrder := lOrder * 10 + aValue;
        if aValue = 1 then
        begin
          maxBusObj(lBus).Post<Integer>(2);
          maxBusObj(lBus).Post<Integer>(3);
          lRejected := not maxBusObj(lBus).TryPost<Integer>(4);
        end;
      end);
    maxBusObj(lBus).Post<Integer>(1);
    Check(lRejected);
    CheckEquals(12, lOrder);
    CheckEquals(12, lTarget.Order);
  finally
    lManual := nil;
    AutoUnsubscribe(lTarget);
    lTarget.Free;
    maxBusObj(lBus).SetPolicyFor<Integer>(lPrevious);
    lBus.Clear;
  end;
end;

procedure TTestAutoAdmission.MixedFailuresAggregate;
var
  lBus: ImaxBus;
  lTarget: TAutoProbe;
  lManual: ImaxSubscription;
  lCount: Integer;
begin
  lBus := maxBus;
  lBus.Clear;
  lTarget := TAutoProbe.Create;
  lTarget.Fail := True;
  lCount := 0;
  try
    AutoSubscribe(lTarget);
    lManual := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        raise Exception.Create('manual');
      end);
    try
      maxBusObj(lBus).Post<Integer>(7);
    except
      on e: EmaxDispatchError do
      begin
        lCount := e.Inner.Count;
        CheckEquals(2, Length(e.Details));
        CheckEquals('manual', e.Inner[0].Message);
        CheckEquals('attributed', e.Inner[1].Message);
        CheckEquals(0, e.Details[0].SubscriberIndex);
        CheckEquals(1, e.Details[1].SubscriberIndex);
      end;
    end;
    CheckEquals(2, lCount);
    CheckEquals(7, lTarget.Order);
  finally
    lManual := nil;
    AutoUnsubscribe(lTarget);
    lTarget.Free;
    lBus.Clear;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestAutoAdmission);

end.
