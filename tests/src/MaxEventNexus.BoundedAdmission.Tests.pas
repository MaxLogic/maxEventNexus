unit MaxEventNexus.BoundedAdmission.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestBoundedAdmission = class(TmaxTestCase)
  published
    procedure ClosedMailboxKeepsAttributedReceiver;
    procedure AcceptedHandoffIsQueued;
    procedure AllRejectedIsDropped;
    procedure MixedAndBusyStayDistinct;
  end;

implementation

function Bounded: TmaxQueuePolicy;
begin
  Result := Default(TmaxQueuePolicy);
  Result.MaxDepth := 1;
  Result.Overflow := DropNewest;
end;

procedure TTestBoundedAdmission.AcceptedHandoffIsQueued;
var
  lBus: ImaxBus;
  lMailbox: ImaxMailbox;
  lSub: ImaxSubscription;
  lLast: Integer;
begin
  lLast := 0;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lMailbox := TmaxMailbox.Create;
  lSub := maxBusObj(lBus).SubscribeIn<Integer>(lMailbox,
    procedure(const aValue: Integer)
    begin
      lLast := aValue;
    end);
  maxBusObj(lBus).SetPolicyFor<Integer>(Bounded);
  CheckEquals(Ord(Queued), Ord(maxBusObj(lBus).PostResult<Integer>(7)));
  CheckEquals(1, lMailbox.PendingCount);
  CheckEquals(1, lMailbox.PumpAll);
  CheckEquals(7, lLast);
  lMailbox.Close;
  Check(not maxBusObj(lBus).TryPost<Integer>(8));
  CheckEquals(Ord(Dropped), Ord(maxBusObj(lBus).PostResult<Integer>(9)));
  CheckEquals(2, maxBusObj(lBus).GetStatsFor<Integer>.DroppedTotal);
  lSub.Unsubscribe;
end;

procedure TTestBoundedAdmission.AllRejectedIsDropped;
var
  lBus: ImaxBus;
  lMailbox: ImaxMailbox;
  s1, s2: ImaxSubscription;
  lPolicy: TmaxMailboxPolicy;
  lLast: Integer;
begin
  lLast := 0;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lPolicy := Default(TmaxMailboxPolicy);
  lPolicy.MaxDepth := 1;
  lMailbox := TmaxMailbox.Create(lPolicy);
  s1 := maxBusObj(lBus).SubscribeGuidOfIn<IIntEvent>(lMailbox,
    procedure(const aValue: IIntEvent)
    begin
      lLast := aValue.GetValue;
    end);
  s2 := maxBusObj(lBus).SubscribeNamedOfIn<Integer>('job', lMailbox,
    procedure(const aValue: Integer)
    begin
      lLast := aValue;
    end);
  maxBusObj(lBus).SetPolicyGuidOf<IIntEvent>(Bounded);
  maxBusObj(lBus).SetPolicyNamed('job', Bounded);
  CheckEquals(Ord(Queued), Ord(maxBusObj(lBus).PostResultGuidOf<IIntEvent>(TIntEvent.Create(7))));
  Check(not maxBusObj(lBus).TryPostNamedOf<Integer>('job', 8));
  CheckEquals(Ord(Dropped), Ord(maxBusObj(lBus).PostResultNamedOf<Integer>('job', 9)));
  Check(not maxBusObj(lBus).TryPostGuidOf<IIntEvent>(TIntEvent.Create(10)));
  CheckEquals(1, maxBusObj(lBus).GetStatsGuidOf<IIntEvent>.DroppedTotal);
  CheckEquals(1, lMailbox.PumpAll);
  CheckEquals(7, lLast);
  s1.Unsubscribe;
  s2.Unsubscribe;
end;

procedure TTestBoundedAdmission.MixedAndBusyStayDistinct;
var
  lBus: ImaxBus;
  lMailbox: ImaxMailbox;
  s1, s2: ImaxSubscription;
  lNested: TmaxPostResult;
  lLast: Integer;
begin
  lLast := 0;
  lNested := NoTopic;
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lMailbox := TmaxMailbox.Create;
  s1 := maxBusObj(lBus).SubscribeIn<Integer>(lMailbox,
    procedure(const aValue: Integer)
    begin
      lLast := -1;
    end);
  s2 := maxBusObj(lBus).Subscribe<Integer>(
    procedure(const aValue: Integer)
    begin
      lLast := aValue;
      if aValue = 1 then
        lNested := maxBusObj(lBus).PostResult<Integer>(2);
    end);
  try
    maxBusObj(lBus).SetPolicyFor<Integer>(Bounded);
    lMailbox.Close;
    CheckEquals(Ord(DispatchedInline), Ord(maxBusObj(lBus).PostResult<Integer>(1)));
    CheckEquals(Ord(Queued), Ord(lNested));
    CheckEquals(2, lLast);
    CheckEquals(2, maxBusObj(lBus).GetStatsFor<Integer>.DroppedTotal);
  finally
    s1.Unsubscribe;
    s2.Unsubscribe;
  end;
end;

type
  TBoundedReceiver = class
  public
    Hits: Integer;
    [maxSubscribe]
    procedure Receive(const aValue: Integer);
  end;

procedure TBoundedReceiver.Receive(const aValue: Integer);
begin
  Inc(Hits);
end;

procedure TTestBoundedAdmission.ClosedMailboxKeepsAttributedReceiver;
var
  lBus: ImaxBus;
  lPrevious: TmaxQueuePolicy;
  lTarget: TBoundedReceiver;
  lMailbox: ImaxMailbox;
  lSub: ImaxSubscription;
begin
  lBus := maxBus;
  lBus.Clear;
  lPrevious := maxBusObj(lBus).GetPolicyFor<Integer>;
  lTarget := TBoundedReceiver.Create;
  try
    AutoSubscribe(lTarget);
    lMailbox := TmaxMailbox.Create;
    lSub := maxBusObj(lBus).SubscribeIn<Integer>(lMailbox,
      procedure(const aValue: Integer)
      begin
        raise Exception.Create('closed mailbox invoked');
      end);
    lMailbox.Close;
    maxBusObj(lBus).SetPolicyFor<Integer>(Bounded);
    Check(maxBusObj(lBus).TryPost<Integer>(1), 'Attributed receiver skipped');
    CheckEquals(1, lTarget.Hits);
    CheckEquals(Ord(DispatchedInline), Ord(maxBusObj(lBus).PostResult<Integer>(2)));
    CheckEquals(2, lTarget.Hits);
  finally
    lSub := nil;
    AutoUnsubscribe(lTarget);
    lTarget.Free;
    maxBusObj(lBus).SetPolicyFor<Integer>(lPrevious);
    lBus.Clear;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestBoundedAdmission);

end.
