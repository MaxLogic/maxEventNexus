unit MaxEventNexus.WildcardRouting.Tests;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  DUnitX.TestFramework,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter,
  maxLogic.EventNexus.Threading.RawThread, MaxEventNexus.Main.Tests, MaxEventNexus.Testing;

type
  [TestFixture]
  TTestWildcardRouting = class(TmaxTestCase)
  published
    procedure OrderedMatchesAndMisses;
    procedure MutationDuringDispatch;
    procedure MixedAdmission;
    procedure OrderedFailures;
    procedure DrainedBeforeAdmission;
  end;

implementation

procedure TTestWildcardRouting.OrderedMatchesAndMisses;
var
  lOwner: ImaxBus;
  lBus: TmaxBus;
  lOrder: string;
  lSubs: TArray<ImaxSubscription>;

  function Mark(aId: Char): TmaxProc;
  begin
    Result := procedure
      begin
        lOrder := lOrder + aId;
      end;
  end;

begin
  lOwner := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lBus := maxBusObj(lOwner);
  SetLength(lSubs, 5);
  lSubs[0] := lBus.SubscribeNamedWildcard('a*', Mark('S'));
  lSubs[1] := lBus.SubscribeNamedWildcard('A.b*', Mark('1'));
  lSubs[2] := lBus.SubscribeNamed('a.b.c', Mark('E'));
  lSubs[3] := lBus.SubscribeNamedWildcard('a.B*', Mark('2'));
  lSubs[4] := lBus.SubscribeNamedWildcard('a.d*', Mark('X'));
  CheckEquals(Ord(NoTopic), Ord(lBus.PostResultNamed('other')));
  Check(lBus.TryPostNamed('other'));
  CheckEquals(Ord(NoTopic), Ord(lBus.PostResultNamed('OTHER')));
  CheckEquals(Ord(DispatchedInline), Ord(lBus.PostResultNamed('A.B.C')));
  CheckEquals('E12S', lOrder);
  lBus.PostNamed('a');
  CheckEquals('E12SS', lOrder);
  lBus.Clear;
  CheckEquals(Ord(NoTopic), Ord(lBus.PostResultNamed('a.b.unseen')));
end;

procedure TTestWildcardRouting.MutationDuringDispatch;
var
  lOwner: ImaxBus;
  lBus: TmaxBus;
  lFirst, lRemoved, lAdded: ImaxSubscription;
  lOrder: string;
  lNested: TmaxPostResult;
begin
  lOwner := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lBus := maxBusObj(lOwner);
  lRemoved := lBus.SubscribeNamedWildcard('*',
    procedure
    begin
      lOrder := lOrder + 'X';
    end);
  lFirst := lBus.SubscribeNamed('event',
    procedure
    begin
      lOrder := lOrder + 'E';
      if lAdded <> nil then
        Exit;
      lRemoved.Unsubscribe;
      lAdded := lBus.SubscribeNamedWildcard('e*',
        procedure
        begin
          lOrder := lOrder + 'N';
        end);
      lNested := lBus.PostResultNamed('EVENT');
    end);
  CheckEquals(Ord(DispatchedInline), Ord(lBus.PostResultNamed('event')));
  CheckEquals(Ord(Queued), Ord(lNested));
  CheckEquals('EEN', lOrder);
  lAdded.Unsubscribe;
  lFirst.Unsubscribe;
end;

procedure TTestWildcardRouting.MixedAdmission;
var
  lOwner: ImaxBus;
  lBus: TmaxBus;
  lPolicy: TmaxMailboxPolicy;
  lMailbox: ImaxMailbox;
  lExact, lWild: ImaxSubscription;
  lOrder: string;
begin
  lOwner := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lBus := maxBusObj(lOwner);
  lPolicy := Default(TmaxMailboxPolicy);
  lPolicy.MaxDepth := 1;
  lMailbox := TmaxMailbox.Create(lPolicy);
  lExact := lBus.SubscribeNamedIn('job', lMailbox,
    procedure
    begin
      lOrder := lOrder + 'M';
    end);
  lWild := lBus.SubscribeNamedWildcard('j*',
    procedure
    begin
      lOrder := lOrder + 'W';
    end);
  CheckEquals(Ord(Queued), Ord(lBus.PostResultNamed('job')));
  CheckEquals(Ord(DispatchedInline), Ord(lBus.PostResultNamed('job')));
  lWild.Unsubscribe;
  CheckEquals(Ord(Dropped), Ord(lBus.PostResultNamed('job')));
  CheckEquals(1, lMailbox.PumpAll);
  CheckEquals('WWM', lOrder);
  lExact.Unsubscribe;
end;

procedure TTestWildcardRouting.OrderedFailures;
var
  lOwner: ImaxBus;
  lBus: TmaxBus;
  lExact, lWild: ImaxSubscription;
begin
  lOwner := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lBus := maxBusObj(lOwner);
  lWild := lBus.SubscribeNamedWildcard('e*',
    procedure
    begin
      raise Exception.Create('wild');
    end);
  lExact := lBus.SubscribeNamed('error',
    procedure
    begin
      raise Exception.Create('exact');
    end);
  try
    lBus.PostResultNamed('ERROR');
    Check(False, 'Missing dispatch errors');
  except
    on e: EmaxDispatchError do
    begin
      CheckEquals(2, Length(e.Details));
      CheckEquals('exact', e.Details[0].ExceptionMessage);
      CheckEquals('wild', e.Details[1].ExceptionMessage);
    end;
  end;
  lExact.Unsubscribe;
  lWild.Unsubscribe;
end;

procedure TTestWildcardRouting.DrainedBeforeAdmission;
var
  lOwner: ImaxBus;
  lBus: TmaxBus;
  lSub: ImaxSubscription;
  lStarted, lRelease, lDone: TEvent;
  lWorker: TThread;
  lHits: Integer;
  lDrained: Boolean;
  lResult: TmaxPostResult;
begin
  lOwner := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lBus := maxBusObj(lOwner);
  lStarted := TEvent.Create(nil, True, False, '');
  lRelease := TEvent.Create(nil, True, False, '');
  lDone := TEvent.Create(nil, True, False, '');
  lHits := 0;
  lDrained := False;
  lWorker := nil;
  try
    lSub := lBus.SubscribeNamed('busy',
      procedure
      begin
        if TInterlocked.Increment(lHits) = 1 then
        begin
          lStarted.SetEvent;
          if lRelease.WaitFor(5000) <> wrSignaled then
            raise Exception.Create('Release timed out');
        end;
      end);
    lWorker := TThread.CreateAnonymousThread(
      procedure
      begin
        lBus.PostNamed('busy');
        lDone.SetEvent;
      end);
    lWorker.FreeOnTerminate := False;
    lWorker.Start;
    Check(lStarted.WaitFor(5000) = wrSignaled);
    // Drain the first post between the second post's AddPost and admission.
    maxSetMetricCallback(
      procedure(const aName: string; const aStats: TmaxTopicStats)
      begin
        maxSetMetricCallback(nil);
        lRelease.SetEvent;
        lDrained := lDone.WaitFor(5000) = wrSignaled;
      end);
    lResult := lBus.PostResultNamed('busy');
    Check(lDrained);
    CheckEquals(2, lHits);
    CheckEquals(Ord(DispatchedInline), Ord(lResult));
  finally
    maxSetMetricCallback(nil);
    lRelease.SetEvent;
    lWorker.Free;
    if lSub <> nil then
      lSub.Unsubscribe;
    lDone.Free;
    lRelease.Free;
    lStarted.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TTestWildcardRouting);

end.
