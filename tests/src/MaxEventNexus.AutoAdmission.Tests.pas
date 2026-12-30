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
    procedure FailureStillDrains;
    procedure StrictRejectionKeepsManualFailure;
    procedure OtherFamiliesRejectTogether;
  end;

implementation

type
  TAutoProbe = class
  public
    Order, NamedValue, GuidValue, NamedHits, GuidHits: Integer;
    Fail, Reenter: Boolean;
    [maxSubscribe]
    procedure Receive(const aValue: Integer);
    [maxSubscribe('auto.admission')]
    procedure ReceiveName(const aValue: Integer);
    [maxSubscribe]
    procedure ReceiveGuid(const aValue: IIntEvent);
  end;

  TMainProbe = class
  public
    [maxSubscribe(TmaxDelivery.Main)]
    procedure Receive(const aValue: Integer);
  end;

procedure TMainProbe.Receive(const aValue: Integer);
begin
  raise Exception.Create('Unexpected Main callback');
end;

procedure TAutoProbe.Receive(const aValue: Integer);
begin
  Order := Order * 10 + aValue;
  if Reenter and (aValue = 1) then
  begin
    maxBusObj.Post<Integer>(2);
    raise Exception.Create('first');
  end;
  if Fail then
    raise Exception.Create('attributed');
end;

procedure TAutoProbe.ReceiveName(const aValue: Integer);
begin
  Inc(NamedHits);
  NamedValue := aValue;
end;

procedure TAutoProbe.ReceiveGuid(const aValue: IIntEvent);
begin
  Inc(GuidHits);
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

procedure TTestAutoAdmission.FailureStillDrains;
var
  lBus: ImaxBus;
  lTarget: TAutoProbe;
  lPrevious, lPolicy: TmaxQueuePolicy;
  lErrors, i: Integer;
begin
  lBus := maxBus;
  lBus.Clear;
  lPrevious := maxBusObj(lBus).GetPolicyFor<Integer>;
  lTarget := TAutoProbe.Create;
  try
    AutoSubscribe(lTarget);
    lTarget.Reenter := True;
    lPolicy := Default(TmaxQueuePolicy);
    for i := 0 to 1 do
    begin
      lPolicy.MaxDepth := i;
      maxBusObj(lBus).SetPolicyFor<Integer>(lPolicy);
      lTarget.Order := 0;
      lErrors := 0;
      try
        maxBusObj(lBus).Post<Integer>(1);
      except
        on e: EmaxDispatchError do
          lErrors := e.Inner.Count;
      end;
      CheckEquals(1, lErrors);
      CheckEquals(12, lTarget.Order);
      CheckEquals(i + 1, maxBusObj(lBus).GetStatsFor<Integer>.ExceptionsTotal);
    end;
  finally
    AutoUnsubscribe(lTarget);
    lTarget.Free;
    maxBusObj(lBus).SetPolicyFor<Integer>(lPrevious);
    lBus.Clear;
  end;
end;

procedure BoundAutoTopics(const aBus: ImaxBus; const aName: string);
var
  lPolicy: TmaxQueuePolicy;
begin
  lPolicy := Default(TmaxQueuePolicy);
  lPolicy.MaxDepth := 1;
  lPolicy.Overflow := DropNewest;
  maxBusObj(aBus).SetPolicyNamed(aName, lPolicy);
  maxBusObj(aBus).SetPolicyGuidOf<IIntEvent>(lPolicy);
end;

procedure TTestAutoAdmission.OtherFamiliesRejectTogether;
const
  cName = 'auto.admission';
var
  lBus: ImaxBus;
  lTarget: TAutoProbe;
  lOldNamed, lOldGuid: TmaxQueuePolicy;
  lSubs: array[1..2] of ImaxSubscription;
  lNamed, lGuid: Integer;
begin
  lBus := maxBus;
  lBus.Clear;
  lNamed := 0;
  lGuid := 0;
  lOldNamed := maxBusObj(lBus).GetPolicyNamed(cName);
  lOldGuid := maxBusObj(lBus).GetPolicyGuidOf<IIntEvent>;
  lTarget := TAutoProbe.Create;
  try
    AutoSubscribe(lTarget);
    lSubs[1] := maxBusObj(lBus).SubscribeNamedOf<Integer>(cName,
      procedure(const aValue: Integer)
      begin
        lNamed := lNamed * 10 + aValue;
        if aValue = 1 then
        begin
          maxBusObj(lBus).PostNamedOf<Integer>(cName, 2);
          maxBusObj(lBus).PostNamedOf<Integer>(cName, 3);
        end;
      end);
    lSubs[2] := maxBusObj(lBus).SubscribeGuidOf<IIntEvent>(
      procedure(const aValue: IIntEvent)
      begin
        lGuid := lGuid * 10 + aValue.GetValue;
        if aValue.GetValue = 1 then
        begin
          maxBusObj(lBus).PostGuidOf<IIntEvent>(TIntEvent.Create(2));
          maxBusObj(lBus).PostGuidOf<IIntEvent>(TIntEvent.Create(3));
        end;
      end);
    BoundAutoTopics(lBus, cName);
    maxBusObj(lBus).PostNamedOf<Integer>(cName, 1);
    maxBusObj(lBus).PostGuidOf<IIntEvent>(TIntEvent.Create(1));
    CheckEquals(12, lNamed);
    CheckEquals(12, lGuid);
    CheckEquals(2, lTarget.NamedHits);
    CheckEquals(2, lTarget.GuidHits);
    CheckEquals(2, lTarget.NamedValue);
    CheckEquals(2, lTarget.GuidValue);
  finally
    lSubs[1] := nil;
    lSubs[2] := nil;
    AutoUnsubscribe(lTarget);
    lTarget.Free;
    maxBusObj(lBus).SetPolicyNamed(cName, lOldNamed);
    maxBusObj(lBus).SetPolicyGuidOf<IIntEvent>(lOldGuid);
    lBus.Clear;
  end;
end;

procedure TTestAutoAdmission.StrictRejectionKeepsManualFailure;
var
  lBus: ImaxBus;
  lTarget: TMainProbe;
  lManual: ImaxSubscription;
  lThread: TThread;
  lErrors: Integer;
  lPrevious: TmaxMainThreadPolicy;
begin
  lBus := maxBus;
  lBus.Clear;
  lPrevious := gMainThreadPolicy;
  lTarget := TMainProbe.Create;
  lErrors := 0;
  try
    maxSetMainThreadPolicy(Strict);
    AutoSubscribe(lTarget);
    lManual := maxBusObj(lBus).Subscribe<Integer>(
      procedure(const aValue: Integer)
      begin
        raise Exception.Create('manual');
      end);
    lThread := TThread.CreateAnonymousThread(
      procedure
      begin
        try
          maxBusObj(lBus).Post<Integer>(1);
        except
          on e: EmaxDispatchError do
            if (Length(e.Details) = 2) and (e.Details[0].ExceptionMessage = 'manual') and
              (e.Details[1].ExceptionClassName = 'EmaxMainThreadRequired') and
              (e.Details[1].Delivery = TmaxDelivery.Main) and (e.Details[1].SubscriberToken <> 0) and
              (e.Details[1].SubscriberKind = TmaxDispatchSubscriberKind.Exact) and
              (e.Details[1].SubscriberIndex = 1) then
              lErrors := e.Inner.Count;
        end;
      end);
    lThread.FreeOnTerminate := False;
    try
      lThread.Start;
      lThread.WaitFor;
      Check(lThread.FatalException = nil, 'Manual failure lost to strict rejection');
      CheckEquals(2, lErrors);
    finally
      lThread.Free;
    end;
  finally
    maxSetMainThreadPolicy(lPrevious);
    lManual := nil;
    AutoUnsubscribe(lTarget);
    lTarget.Free;
    lBus.Clear;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestAutoAdmission);

end.
