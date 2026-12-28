program PlatformLifetimeProbe;

{$APPTYPE CONSOLE}

uses
  System.Classes, System.SysUtils,
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.RawThread;

type
  TReceiver = class
  public
    class var Hits: Integer;
    procedure Receive(const aValue: Integer);
  end;

procedure TReceiver.Receive(const aValue: Integer);
begin
  Inc(Hits, aValue);
end;

procedure RunProbe;
var
  lBus: ImaxBus;
  lTarget: TReceiver;
  lWeak, lQueued: ImaxSubscription;
  lMailbox: ImaxMailbox;
  lOwner, lThreadId: TThreadID;
  lThread: TThread;
begin
  lBus := TmaxBus.Create(TmaxRawThreadScheduler.Create);
  lTarget := TReceiver.Create;
  try
    lWeak := maxBusObj(lBus).Subscribe<Integer>(lTarget.Receive);
    maxBusObj(lBus).Post<Integer>(1);
    if not lWeak.IsActive or (TReceiver.Hits <> 1) then
      raise Exception.Create('Live weak receiver missed its event');
  finally
    lTarget.Free;
  end;
  maxBusObj(lBus).Post<Integer>(2);
  if lWeak.IsActive or (TReceiver.Hits <> 1) then
    raise Exception.Create('Destroyed receiver stayed active');

  lOwner := TThread.CurrentThread.ThreadID;
  lThreadId := 0;
  lMailbox := TmaxMailbox.Create;
  lQueued := maxBusObj(lBus).SubscribeNamedIn('platform', lMailbox,
    procedure
    begin
      lThreadId := TThread.CurrentThread.ThreadID;
    end);
  lThread := TThread.CreateAnonymousThread(
    procedure
    begin
      lBus.PostNamed('platform');
    end);
  lThread.FreeOnTerminate := False;
  try
    lThread.Start;
    lThread.WaitFor;
    if (lThread.FatalException <> nil) or (lThreadId <> 0) then
      raise Exception.Create('Mailbox producer failed or invoked inline');
  finally
    lThread.Free;
  end;
  if not lMailbox.PumpOne(1000) or (lThreadId <> lOwner) then
    raise Exception.Create('Owner-thread mailbox delivery failed');
  lQueued.Unsubscribe;
  lBus.Clear;
end;

begin
  RunProbe;
  Writeln('PASS live weak receiver, destroyed weak receiver, owner-thread mailbox');
end.
