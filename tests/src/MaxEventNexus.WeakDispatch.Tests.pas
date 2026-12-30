unit MaxEventNexus.WeakDispatch.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.DeferredReset.Tests, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestWeakDispatch = class(TmaxTestCase)
  published
    procedure DeadTargetDoesNotReject;
    procedure DestroyedAfterScheduling;
    procedure ReusedAddressIsSkipped;
    procedure StrongDeliveryStillWorks;
    procedure StickyAfterDestruction;
    procedure AttributedAfterDestruction;
  end;

implementation

type
  TProbe = class
  private
    class var fStorage: Pointer;
  public
    class var Hits: Integer;
    class function NewInstance: TObject; override;
    procedure FreeInstance; override;
    class procedure ReleaseStorage;
    [maxSubscribe('weak.signal', TmaxDelivery.Async)]
    procedure Signal;
    [maxSubscribe(TmaxDelivery.Async)]
    procedure Receive(const aValue: Integer);
    procedure ReceiveGuid(const aValue: IIntEvent);
  end;

class function TProbe.NewInstance: TObject;
begin
  if fStorage = nil then
    Exit(inherited NewInstance);
  Result := InitInstance(fStorage);
  fStorage := nil;
end;

procedure TProbe.FreeInstance;
begin
  CleanupInstance;
  fStorage := Pointer(Self);
end;

class procedure TProbe.ReleaseStorage;
begin
  if fStorage <> nil then
    FreeMem(fStorage);
  fStorage := nil;
end;

procedure TProbe.Signal;
begin
  Inc(Hits);
end;

procedure TProbe.Receive(const aValue: Integer);
begin
  Inc(Hits);
end;

procedure TProbe.ReceiveGuid(const aValue: IIntEvent);
begin
  Inc(Hits);
end;

procedure TTestWeakDispatch.DestroyedAfterScheduling;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lTarget: TProbe;
  s1, s2, s3: ImaxSubscription;
begin
  TProbe.Hits := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lTarget := TProbe.Create;
  try
    s1 := maxBusObj(lBus).Subscribe<Integer>(lTarget.Receive, Async);
    s2 := maxBusObj(lBus).SubscribeNamedOf<Integer>('weak', lTarget.Receive, Async);
    s3 := maxBusObj(lBus).SubscribeGuidOf<IIntEvent>(lTarget.ReceiveGuid, Async);
    maxBusObj(lBus).Post<Integer>(1);
    maxBusObj(lBus).PostNamedOf<Integer>('weak', 2);
    maxBusObj(lBus).PostGuidOf<IIntEvent>(TIntEvent.Create(3));
    CheckEquals(3, lHeld.Queue.Count);
    FreeAndNil(lTarget);
    lHeld.Drain;
    CheckEquals(0, TProbe.Hits);
    Check(not (s1.IsActive or s2.IsActive or s3.IsActive));
  finally
    lTarget.Free;
    TProbe.ReleaseStorage;
  end;
end;

procedure TTestWeakDispatch.ReusedAddressIsSkipped;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lTarget: TProbe;
  lAddress: Pointer;
  lOld, lNew: ImaxSubscription;
begin
  TProbe.Hits := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lTarget := TProbe.Create;
  try
    maxBusObj(lBus).EnableSticky<Integer>(True);
    maxBusObj(lBus).Post<Integer>(1);
    lOld := maxBusObj(lBus).Subscribe<Integer>(lTarget.Receive, Async);
    CheckEquals(1, lHeld.Queue.Count);
    lAddress := Pointer(lTarget);
    FreeAndNil(lTarget);
    lTarget := TProbe.Create;
    Check(lAddress = Pointer(lTarget));
    lNew := maxBusObj(lBus).SubscribeGuidOf<IIntEvent>(lTarget.ReceiveGuid);
    lHeld.Drain;
    CheckEquals(0, TProbe.Hits);
    Check(not lOld.IsActive);
    maxBusObj(lBus).PostGuidOf<IIntEvent>(TIntEvent.Create(7));
    CheckEquals(1, TProbe.Hits);
    lNew.Unsubscribe;
  finally
    lTarget.Free;
    TProbe.ReleaseStorage;
  end;
end;

procedure TTestWeakDispatch.StrongDeliveryStillWorks;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lTarget: TProbe;
  lSub: ImaxSubscription;
begin
  TProbe.Hits := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lTarget := TProbe.Create;
  try
    lSub := maxBusObj(lBus).SubscribeStrong<Integer>(lTarget.Receive, Async);
    maxBusObj(lBus).Post<Integer>(1);
    CheckEquals(1, lHeld.Queue.Count);
    lHeld.Drain;
    CheckEquals(1, TProbe.Hits);
    Check(lSub.WaitAndUnsubscribe(0));
  finally
    lTarget.Free;
    TProbe.ReleaseStorage;
  end;
end;

procedure TTestWeakDispatch.StickyAfterDestruction;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lTarget: TProbe;
  s1, s2: ImaxSubscription;
begin
  TProbe.Hits := 0;
  lHeld := THeldScheduler.Create;
  lBus := TmaxBus.Create(lHeld);
  lTarget := TProbe.Create;
  try
    maxBusObj(lBus).EnableStickyNamed('weak', True);
    maxBusObj(lBus).EnableSticky<IIntEvent>(True);
    maxBusObj(lBus).PostNamedOf<Integer>('weak', 1);
    maxBusObj(lBus).PostGuidOf<IIntEvent>(TIntEvent.Create(2));
    s1 := maxBusObj(lBus).SubscribeNamedOf<Integer>('weak', lTarget.Receive, Async);
    s2 := maxBusObj(lBus).SubscribeGuidOf<IIntEvent>(lTarget.ReceiveGuid, Async);
    CheckEquals(2, lHeld.Queue.Count);
    FreeAndNil(lTarget);
    lHeld.Drain;
    CheckEquals(0, TProbe.Hits);
    Check(not (s1.IsActive or s2.IsActive));
  finally
    lTarget.Free;
    TProbe.ReleaseStorage;
  end;
end;

procedure TTestWeakDispatch.AttributedAfterDestruction;
var
  lBus: ImaxBus;
  lHeld: THeldScheduler;
  lPrevious: IEventNexusScheduler;
  lTarget: TProbe;
begin
  TProbe.Hits := 0;
  lBus := maxBus;
  lBus.Clear;
  lPrevious := maxGetAsyncScheduler;
  lHeld := THeldScheduler.Create;
  lTarget := TProbe.Create;
  try
    maxSetAsyncScheduler(lHeld);
    maxBusObj(lBus).EnableStickyNamed('weak.signal', True);
    lBus.PostNamed('weak.signal');
    AutoSubscribe(lTarget);
    CheckEquals(1, lHeld.Queue.Count);
    lHeld.Drain;
    CheckEquals(1, TProbe.Hits);
    TProbe.Hits := 0;
    lBus.PostNamed('weak.signal');
    maxBusObj(lBus).Post<Integer>(3);
    CheckEquals(2, lHeld.Queue.Count);
    FreeAndNil(lTarget);
    lHeld.Drain;
    CheckEquals(0, TProbe.Hits);
    lBus.PostNamed('weak.signal');
    CheckEquals(0, lHeld.Queue.Count);
  finally
    maxBusObj(lBus).EnableStickyNamed('weak.signal', False);
    lBus.Clear;
    maxSetAsyncScheduler(lPrevious);
    lTarget.Free;
    TProbe.ReleaseStorage;
  end;
end;

procedure TTestWeakDispatch.DeadTargetDoesNotReject;
var
  lBus: ImaxBus;
  lSub: ImaxSubscription;
  lTarget: TWeakTargetProbe;
  lStatus: TmaxPostResult;
begin
  lBus := TmaxBus.Create(THeldScheduler.Create);
  lTarget := TWeakTargetProbe.Create;
  lSub := maxBusObj(lBus).Subscribe<Integer>(lTarget.OnInt);
  lTarget.Free;
  Check(maxBusObj(lBus).TryPost<Integer>(1), 'No receiver rejected the direct post');
  Check(not lSub.IsActive);
  maxBusObj(lBus).EnableSticky<Integer>(True);
  lTarget := TWeakTargetProbe.Create;
  lSub := maxBusObj(lBus).Subscribe<Integer>(lTarget.OnInt);
  lTarget.Free;
  lStatus := maxBusObj(lBus).PostResult<Integer>(2);
  CheckEquals(Ord(TmaxPostResult.DispatchedInline), Ord(lStatus));
  Check(not lSub.IsActive);
  CheckEquals(0, maxBusObj(lBus).GetTotals.DroppedTotal);
end;

initialization
  TDUnitX.RegisterTestFixture(TTestWeakDispatch);

end.
