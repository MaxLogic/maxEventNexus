unit maxLogic.EventNexus.Mailbox;

interface

uses
  System.Classes, System.Diagnostics, System.Generics.Collections, System.Generics.Defaults,
  System.SyncObjs, System.SysUtils, System.TypInfo,
  maxLogic.EventNexus.Threading.Adapter;

const
  cMaxWaitInfinite = High(Cardinal);

type
  EmaxMailboxWrongThread = class(Exception);

  TmaxMailboxOverflow = (MailboxDropNewest, MailboxDropOldest, MailboxBlock, MailboxDeadline);

  TmaxMailboxPolicy = record
    MaxDepth: Integer;
    Overflow: TmaxMailboxOverflow;
    DeadlineUs: Int64;
  end;

  ImaxMailbox = interface
    ['{07D0EC28-2E2E-486A-8C33-9DF264E4D50D}']
    function IsCurrent: Boolean;
    function Describe: string;
    function TryPost(const aProc: TmaxProc): Boolean;
    function PumpOne(aTimeoutMs: Cardinal = cMaxWaitInfinite): Boolean;
    function PumpAll(aMaxItems: Integer = MaxInt): Integer;
    function PendingCount: Integer;
    procedure Close(aDiscardPending: Boolean = True);
    function IsClosed: Boolean;
  end;

  ImaxMailboxWorkItem = interface
    ['{B5A0E61B-2218-49D9-AF8D-7D4E49A54A3A}']
    function ShouldPurge(const aOwner: TObject; aGeneration: Int64): Boolean;
    function Invoke: Boolean;
  end;

  // Optional for bus work. The queue checks this under its lock, including after a wait.
  ImaxMailboxAdmission = interface
    ['{127DF4F6-B502-4E0E-8538-9813ACAFFA61}']
    function CanEnqueue: Boolean;
  end;

  TmaxMailboxQueueEntry = class
  private
    fCoalesceIdentity: string;
    fHasCoalesceIdentity: Boolean;
    fWorkItem: ImaxMailboxWorkItem;
  public
    constructor Create(const aWorkItem: ImaxMailboxWorkItem; const aCoalesceIdentity: string;
      aHasCoalesceIdentity: Boolean);
    function HasCoalesceIdentity: Boolean;
    function Invoke: Boolean;
    function ShouldPurge(const aOwner: TObject; aGeneration: Int64): Boolean;
    property CoalesceIdentity: string read fCoalesceIdentity;
    property WorkItem: ImaxMailboxWorkItem read fWorkItem write fWorkItem;
  end;
  ImaxBusMailbox = interface
    ['{4A7C7E41-86A3-4B4D-91F1-BA6B7E19C451}']
    function GetObject: TObject;
    function TryPostItem(const aItem: ImaxMailboxWorkItem): Boolean;
    function TryPostCoalescedItem(const aCoalesceIdentity: string; const aItem: ImaxMailboxWorkItem): Boolean;
    procedure PurgeOwner(const aOwner: TObject; aGeneration: Int64);
  end;

  // The bus keeps this reference so it can purge pending work even after unsubscribe.
  ImaxMailboxReference = interface
    ['{6EAA760F-0907-4116-B06E-1D157B047D3D}']
    function Identity: TObject;
    function Pin: ImaxBusMailbox;
    procedure Detach;
  end;

  TmaxMailbox = class(TInterfacedObject, ImaxMailbox, ImaxBusMailbox)
  private
    fClosed: Boolean;
    fCoalesceIndex: TDictionary<string, TmaxMailboxQueueEntry>;
    fLock: TObject;
    fOwnerThreadId: TThreadID;
    fPolicy: TmaxMailboxPolicy;
    fQueue: TQueue<TmaxMailboxQueueEntry>;
    fReference: ImaxMailboxReference;
    function TryPin: ImaxBusMailbox;
    procedure DiscardLocked(aRemoved: TObjectList<TmaxMailboxQueueEntry>; aAll: Boolean;
      aOwner: TObject; aGeneration: Int64);
    function TakeNext(aTimeoutMs: Cardinal; const aStarted: TStopwatch): TmaxMailboxQueueEntry;
    class function DeadlineMsFromPolicy(const aPolicy: TmaxMailboxPolicy): Int64; static;
    function DropOldestLocked: TmaxMailboxQueueEntry;
    procedure EnsureCurrentThread;
    procedure EnqueueLocked(const aEntry: TmaxMailboxQueueEntry);
    function HasPendingCapacityLocked: Boolean;
    class function NormalizePolicy(const aPolicy: TmaxMailboxPolicy): TmaxMailboxPolicy; static;
    procedure RemoveCoalesceIdentityForEntry(const aEntry: TmaxMailboxQueueEntry);
    function TryReplacePendingLocked(const aCoalesceIdentity: string; const aItem: ImaxMailboxWorkItem;
      out aPrevious: ImaxMailboxWorkItem): Boolean;
    function TryPostWorkItem(const aItem: ImaxMailboxWorkItem; aHasCoalesceIdentity: Boolean;
      const aCoalesceIdentity: string): Boolean;
    function TryWaitForCapacityLocked(const aStarted: TStopwatch; aDeadlineMs: Int64): Boolean;
  public
    constructor Create; overload;
    constructor Create(const aPolicy: TmaxMailboxPolicy); overload;
    procedure BeforeDestruction; override;
    destructor Destroy; override;
    function IsCurrent: Boolean;
    function Describe: string;
    function TryPost(const aProc: TmaxProc): Boolean;
    function PumpOne(aTimeoutMs: Cardinal = cMaxWaitInfinite): Boolean;
    function PumpAll(aMaxItems: Integer = MaxInt): Integer;
    function PendingCount: Integer;
    procedure Close(aDiscardPending: Boolean = True);
    function IsClosed: Boolean;

    function GetObject: TObject;
    function TryPostItem(const aItem: ImaxMailboxWorkItem): Boolean;
    function TryPostCoalescedItem(const aCoalesceIdentity: string; const aItem: ImaxMailboxWorkItem): Boolean;
    procedure PurgeOwner(const aOwner: TObject; aGeneration: Int64);
  end;

function MailboxReference(const aMailbox: ImaxBusMailbox): ImaxMailboxReference;

implementation

type
  TMailboxReference = class(TInterfacedObject, ImaxMailboxReference)
  private
    fOwner: TmaxMailbox;
    fAdapter: ImaxBusMailbox;
  public
    constructor Create(aOwner: TmaxMailbox; const aAdapter: ImaxBusMailbox);
    function Identity: TObject;
    function Pin: ImaxBusMailbox;
    procedure Detach;
  end;

  TmaxMailboxProcItem = class(TInterfacedObject, ImaxMailboxWorkItem)
  private
    fProc: TmaxProc;
  public
    constructor Create(const aProc: TmaxProc);
    function ShouldPurge(const aOwner: TObject; aGeneration: Int64): Boolean;
    function Invoke: Boolean;
  end;

function MailboxReference(const aMailbox: ImaxBusMailbox): ImaxMailboxReference;
var
  lOwner: TObject;
begin
  lOwner := aMailbox.GetObject;
  if lOwner is TmaxMailbox then
    Result := TmaxMailbox(lOwner).fReference
  else
    // An external adapter without a pin protocol must supply a real reference.
    Result := TMailboxReference.Create(nil, aMailbox);
end;

constructor TMailboxReference.Create(aOwner: TmaxMailbox; const aAdapter: ImaxBusMailbox);
begin
  inherited Create;
  fOwner := aOwner;
  fAdapter := aAdapter;
end;

function TMailboxReference.Identity: TObject;
begin
  if fAdapter <> nil then
    Exit(fAdapter.GetObject);
  // Only for pointer comparison. Pin before using the mailbox.
  Result := fOwner;
end;

function TMailboxReference.Pin: ImaxBusMailbox;
begin
  TMonitor.Enter(Self);
  try
    if fOwner <> nil then
      Result := fOwner.TryPin
    else
      Result := fAdapter;
  finally
    TMonitor.Exit(Self);
  end;
end;

procedure TMailboxReference.Detach;
begin
  TMonitor.Enter(Self);
  try
    fOwner := nil;
  finally
    TMonitor.Exit(Self);
  end;
end;

constructor TmaxMailboxQueueEntry.Create(const aWorkItem: ImaxMailboxWorkItem; const aCoalesceIdentity: string;
  aHasCoalesceIdentity: Boolean);
begin
  inherited Create;
  fCoalesceIdentity := aCoalesceIdentity;
  fHasCoalesceIdentity := aHasCoalesceIdentity;
  fWorkItem := aWorkItem;
end;

function TmaxMailboxQueueEntry.HasCoalesceIdentity: Boolean;
begin
  Result := fHasCoalesceIdentity;
end;

function TmaxMailboxQueueEntry.Invoke: Boolean;
begin
  Result := (fWorkItem <> nil) and fWorkItem.Invoke;
end;

function TmaxMailboxQueueEntry.ShouldPurge(const aOwner: TObject; aGeneration: Int64): Boolean;
begin
  Result := (fWorkItem = nil) or fWorkItem.ShouldPurge(aOwner, aGeneration);
end;

constructor TmaxMailboxProcItem.Create(const aProc: TmaxProc);
begin
  inherited Create;
  fProc := aProc;
end;

function TmaxMailboxProcItem.ShouldPurge(const aOwner: TObject; aGeneration: Int64): Boolean;
begin
  Result := False;
end;

function TmaxMailboxProcItem.Invoke: Boolean;
begin
  Result := ProcAssigned(fProc);
  if Result then
    fProc();
end;

constructor TmaxMailbox.Create;
begin
  Create(Default(TmaxMailboxPolicy));
end;

constructor TmaxMailbox.Create(const aPolicy: TmaxMailboxPolicy);
begin
  inherited Create;
  fClosed := False;
  fCoalesceIndex := TDictionary<string, TmaxMailboxQueueEntry>.Create(TStringComparer.Ordinal);
  fLock := TObject.Create;
  fOwnerThreadId := TThread.CurrentThread.ThreadID;
  fPolicy := NormalizePolicy(aPolicy);
  fQueue := TQueue<TmaxMailboxQueueEntry>.Create;
  fReference := TMailboxReference.Create(Self, nil);
end;

// The reference monitor keeps the object in memory, even during the last _Release.
// Only a positive count allows us to acquire a new reference.
function TmaxMailbox.TryPin: ImaxBusMailbox;
var
  lCount: Integer;
begin
  repeat
    lCount := TInterlocked.CompareExchange(fRefCount, 0, 0);
    if lCount <= 0 then
      Exit(nil);
  until TInterlocked.CompareExchange(fRefCount, lCount + 1, lCount) = lCount;
  Result := Self;
  _Release;
end;

procedure TmaxMailbox.BeforeDestruction;
begin
  inherited;
  if fReference <> nil then
    fReference.Detach;
end;

destructor TmaxMailbox.Destroy;
begin
  if fQueue <> nil then
    Close(True);
  fQueue.Free;
  fCoalesceIndex.Free;
  fLock.Free;
  inherited;
end;

procedure TmaxMailbox.Close(aDiscardPending: Boolean = True);
var
  lRemoved: TObjectList<TmaxMailboxQueueEntry>;
begin
  lRemoved := nil;
  TMonitor.Enter(fLock);
  try
    fClosed := True;
    if aDiscardPending and (fQueue.Count > 0) then
    begin
      lRemoved := TObjectList<TmaxMailboxQueueEntry>.Create(True);
      DiscardLocked(lRemoved, True, nil, 0);
    end;
    TMonitor.PulseAll(fLock);
  finally
    TMonitor.Exit(fLock);
    lRemoved.Free;
  end;
end;

// Rotate the retained entries once, preserving their order. Payload finalizers run
// only after the caller has unlocked the complete queue and its matching index.
procedure TmaxMailbox.DiscardLocked(aRemoved: TObjectList<TmaxMailboxQueueEntry>; aAll: Boolean;
  aOwner: TObject; aGeneration: Int64);
var
  lRemaining: Integer;
begin
  lRemaining := fQueue.Count;
  while lRemaining > 0 do
  begin
    if aAll or fQueue.Peek.ShouldPurge(aOwner, aGeneration) then
      aRemoved.Add(DropOldestLocked)
    else
      fQueue.Enqueue(fQueue.Dequeue);
    Dec(lRemaining);
  end;
end;

class function TmaxMailbox.DeadlineMsFromPolicy(const aPolicy: TmaxMailboxPolicy): Int64;
begin
  Result := 0;
  if aPolicy.DeadlineUs > 0 then
    Result := 1 + (aPolicy.DeadlineUs - 1) div 1000;
end;

function TmaxMailbox.DropOldestLocked: TmaxMailboxQueueEntry;
begin
  Result := fQueue.Dequeue;
  RemoveCoalesceIdentityForEntry(Result);
end;

procedure TmaxMailbox.EnqueueLocked(const aEntry: TmaxMailboxQueueEntry);
begin
  fQueue.Enqueue(aEntry);
  if aEntry.HasCoalesceIdentity then
    fCoalesceIndex.AddOrSetValue(aEntry.CoalesceIdentity, aEntry);
  TMonitor.PulseAll(fLock);
end;

function TmaxMailbox.HasPendingCapacityLocked: Boolean;
begin
  Result := (fPolicy.MaxDepth <= 0) or (fQueue.Count < fPolicy.MaxDepth);
end;

function TmaxMailbox.Describe: string;
var
  lClosed: Boolean;
  lMaxDepth: Integer;
  lOverflow: string;
  lPending: Integer;
begin
  TMonitor.Enter(fLock);
  try
    lClosed := fClosed;
    lMaxDepth := fPolicy.MaxDepth;
    lOverflow := GetEnumName(TypeInfo(TmaxMailboxOverflow), Ord(fPolicy.Overflow));
    lPending := fQueue.Count;
  finally
    TMonitor.Exit(fLock);
  end;
  Result := Format('TmaxMailbox(ownerTid=%d, pending=%d, maxDepth=%d, overflow=%s, closed=%s)',
    [fOwnerThreadId, lPending, lMaxDepth, lOverflow, BoolToStr(lClosed, True)]);
end;

procedure TmaxMailbox.EnsureCurrentThread;
begin
  if not IsCurrent then
    raise EmaxMailboxWrongThread.CreateFmt(
      'Mailbox owner thread mismatch (owner=%d, current=%d)',
      [fOwnerThreadId, TThread.CurrentThread.ThreadID]);
end;

function TmaxMailbox.GetObject: TObject;
begin
  Result := Self;
end;

function TmaxMailbox.IsClosed: Boolean;
begin
  TMonitor.Enter(fLock);
  try
    Result := fClosed;
  finally
    TMonitor.Exit(fLock);
  end;
end;

function TmaxMailbox.IsCurrent: Boolean;
begin
  Result := TThread.CurrentThread.ThreadID = fOwnerThreadId;
end;

function TmaxMailbox.PendingCount: Integer;
begin
  TMonitor.Enter(fLock);
  try
    Result := fQueue.Count;
  finally
    TMonitor.Exit(fLock);
  end;
end;

function TmaxMailbox.PumpAll(aMaxItems: Integer): Integer;
var
  lEntry: TmaxMailboxQueueEntry;
begin
  Result := 0;
  EnsureCurrentThread;
  if aMaxItems <= 0 then
    Exit;

  while Result < aMaxItems do
  begin
    TMonitor.Enter(fLock);
    try
      if fQueue.Count = 0 then
        Exit;
      lEntry := DropOldestLocked;
      TMonitor.PulseAll(fLock);
    finally
      TMonitor.Exit(fLock);
    end;
    try
      if (lEntry <> nil) and lEntry.Invoke then
        Inc(Result);
    finally
      lEntry.Free;
    end;
  end;
end;

function TmaxMailbox.TakeNext(aTimeoutMs: Cardinal; const aStarted: TStopwatch): TmaxMailboxQueueEntry;
var
  lRemainingMs: Int64;
begin
  TMonitor.Enter(fLock);
  try
    while fQueue.Count = 0 do
    begin
      if fClosed or (aTimeoutMs = 0) then
        Exit(nil);
      if aTimeoutMs = cMaxWaitInfinite then
        TMonitor.Wait(fLock, cMaxWaitInfinite)
      else
      begin
        lRemainingMs := Int64(aTimeoutMs) - aStarted.ElapsedMilliseconds;
        if lRemainingMs <= 0 then
          Exit(nil);
        if lRemainingMs > High(Integer) then
          lRemainingMs := High(Integer);
        TMonitor.Wait(fLock, lRemainingMs);
      end;
    end;
    Result := DropOldestLocked;
    TMonitor.PulseAll(fLock);
  finally
    TMonitor.Exit(fLock);
  end;
end;

function TmaxMailbox.PumpOne(aTimeoutMs: Cardinal): Boolean;
var
  lEntry: TmaxMailboxQueueEntry;
  lStarted: TStopwatch;
begin
  EnsureCurrentThread;
  lStarted := TStopwatch.StartNew;
  repeat
    lEntry := TakeNext(aTimeoutMs, lStarted);
    if lEntry = nil then
      Exit(False);
    try
      if lEntry.Invoke then
        Exit(True);
    finally
      lEntry.Free;
    end;
  until (aTimeoutMs <> 0) and (aTimeoutMs <> cMaxWaitInfinite) and (lStarted.ElapsedMilliseconds >= aTimeoutMs);
  Result := False;
end;

procedure TmaxMailbox.PurgeOwner(const aOwner: TObject; aGeneration: Int64);
var
  lRemoved: TObjectList<TmaxMailboxQueueEntry>;
begin
  lRemoved := nil;
  TMonitor.Enter(fLock);
  try
    if fQueue.Count = 0 then
      Exit;
    lRemoved := TObjectList<TmaxMailboxQueueEntry>.Create(True);
    DiscardLocked(lRemoved, False, aOwner, aGeneration);
    TMonitor.PulseAll(fLock);
  finally
    TMonitor.Exit(fLock);
    lRemoved.Free;
  end;
end;

function TmaxMailbox.TryPost(const aProc: TmaxProc): Boolean;
var
  lItem: ImaxMailboxWorkItem;
begin
  if not ProcAssigned(aProc) then
    Exit(False);
  // A const interface parameter takes no reference if admission fails.
  lItem := TmaxMailboxProcItem.Create(aProc);
  Result := TryPostItem(lItem);
end;

function TmaxMailbox.TryPostItem(const aItem: ImaxMailboxWorkItem): Boolean;
begin
  Result := TryPostWorkItem(aItem, False, '');
end;

function TmaxMailbox.TryPostCoalescedItem(const aCoalesceIdentity: string; const aItem: ImaxMailboxWorkItem): Boolean;
begin
  Result := TryPostWorkItem(aItem, True, aCoalesceIdentity);
end;

function TmaxMailbox.TryPostWorkItem(const aItem: ImaxMailboxWorkItem; aHasCoalesceIdentity: Boolean;
  const aCoalesceIdentity: string): Boolean;
var
  lAdmission: ImaxMailboxAdmission;
  lDeadlineMs: Int64;
  lDiscarded: TmaxMailboxQueueEntry;
  lPrevious: ImaxMailboxWorkItem;
  lStarted: TStopwatch;
begin
  lDiscarded := nil;
  Result := False;
  if aItem = nil then
    Exit;

  Supports(aItem, ImaxMailboxAdmission, lAdmission);
  lStarted := TStopwatch.StartNew;
  lDeadlineMs := DeadlineMsFromPolicy(fPolicy);

  TMonitor.Enter(fLock);
  try
    while True do
    begin
      if fClosed or ((lAdmission <> nil) and not lAdmission.CanEnqueue) then
        Exit(False);

      if aHasCoalesceIdentity and TryReplacePendingLocked(aCoalesceIdentity, aItem, lPrevious) then
        Exit(True);

      if HasPendingCapacityLocked then
      begin
        EnqueueLocked(TmaxMailboxQueueEntry.Create(aItem, aCoalesceIdentity, aHasCoalesceIdentity));
        Exit(True);
      end;

      case fPolicy.Overflow of
        MailboxDropNewest:
          Exit(False);
        MailboxDropOldest:
          begin
            lDiscarded := DropOldestLocked;
            EnqueueLocked(TmaxMailboxQueueEntry.Create(aItem, aCoalesceIdentity, aHasCoalesceIdentity));
            Exit(True);
          end;
      else
        if not TryWaitForCapacityLocked(lStarted, lDeadlineMs) then
          Exit(False);
      end;
    end;
  finally
    TMonitor.Exit(fLock);
    lDiscarded.Free;
    lPrevious := nil;
  end;
end;

class function TmaxMailbox.NormalizePolicy(const aPolicy: TmaxMailboxPolicy): TmaxMailboxPolicy;
begin
  Result := aPolicy;
  if Result.MaxDepth < 0 then
    Result.MaxDepth := 0;
  if Result.DeadlineUs < 0 then
    Result.DeadlineUs := 0;
end;

function TmaxMailbox.TryReplacePendingLocked(const aCoalesceIdentity: string; const aItem: ImaxMailboxWorkItem;
  out aPrevious: ImaxMailboxWorkItem): Boolean;
var
  lEntry: TmaxMailboxQueueEntry;
begin
  Result := fCoalesceIndex.TryGetValue(aCoalesceIdentity, lEntry);
  if Result then
  begin
    aPrevious := lEntry.WorkItem;
    lEntry.WorkItem := aItem;
  end;
end;

function TmaxMailbox.TryWaitForCapacityLocked(const aStarted: TStopwatch; aDeadlineMs: Int64): Boolean;
var
  lElapsedMs: Int64;
  lRemainingMs: Int64;
begin
  case fPolicy.Overflow of
    MailboxBlock:
      begin
        TMonitor.Wait(fLock, cMaxWaitInfinite);
        Exit(True);
      end;
    MailboxDeadline:
      begin
        if aDeadlineMs = 0 then
          Exit(False);
        lElapsedMs := aStarted.ElapsedMilliseconds;
        lRemainingMs := aDeadlineMs - lElapsedMs;
        if lRemainingMs <= 0 then
          Exit(False);
        // A finite slice must never become the monitor's infinite timeout.
        if lRemainingMs > High(Integer) then
        begin
          TMonitor.Wait(fLock, High(Integer));
          Exit(True);
        end;
        Result := TMonitor.Wait(fLock, lRemainingMs);
      end;
  else
    Result := False;
  end;
end;

procedure TmaxMailbox.RemoveCoalesceIdentityForEntry(const aEntry: TmaxMailboxQueueEntry);
var
  lMappedEntry: TmaxMailboxQueueEntry;
begin
  if (aEntry = nil) or not aEntry.HasCoalesceIdentity then
    Exit;

  if fCoalesceIndex.TryGetValue(aEntry.CoalesceIdentity, lMappedEntry) and (lMappedEntry = aEntry) then
    fCoalesceIndex.Remove(aEntry.CoalesceIdentity);
end;

end.
