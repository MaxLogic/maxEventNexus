unit maxLogic.EventNexus.Core;

interface

uses
  Classes, SysUtils,
  System.Diagnostics, System.Generics.Collections, System.Generics.Defaults, System.SyncObjs, System.TypInfo, System.Rtti,
  maxLogic.EventNexus.Mailbox, maxLogic.EventNexus.Threading.Adapter;

const
  max_BUS_VERSION = '1.1.0';

type
  TmaxString = string;

  TmaxKeyFunc<t> = reference to function(const aValue: t): TmaxString;

  TMaxStopwatch = TStopwatch;

type
  TmaxObjProcOf<t> = procedure(const aValue: t) of object;

  TmaxProcQueue = TQueue<TmaxProc>;
  TmaxExceptionList = TObjectList<Exception>;

  TmaxMonitorObject = TObject;

  TmaxDelivery = (Posting, Main, Async, Background, Parallel);
  TmaxOverflow = (DropNewest, DropOldest, Block, Deadline);
  TmaxMainThreadPolicy = (Strict, DegradeToAsync, DegradeToPosting);
  TmaxPostResult = (NoTopic, Dropped, Coalesced, Queued, DispatchedInline);

  ImaxSubscription = interface
    ['{28AD34BA-AEDB-4778-B7BF-3F9B981FF58A}']
    procedure Unsubscribe;
    function IsActive: boolean;
    function WaitAndUnsubscribe(aTimeoutMs: Cardinal): Boolean;
  end;

  ImaxDelayedPost = interface
    ['{2F70B998-4889-474A-A8CF-6A22C1381D09}']
    function Cancel: boolean;
    function IsPending: boolean;
  end;

  ImaxBus = interface
    ['{1B8E6C9E-5F96-4F0C-9F88-0B7B8E885D4A}']
    function SubscribeNamed(const aName: TmaxString; const aHandler: TmaxProc; aMode: TmaxDelivery = TmaxDelivery.Posting): ImaxSubscription;
    procedure PostNamed(const aName: TmaxString);
    function TryPostNamed(const aName: TmaxString): boolean;
    function PostDelayedNamed(const aName: TmaxString; aDelayMs: Cardinal): ImaxDelayedPost;

    procedure UnsubscribeAllFor(const aTarget: TObject);
    procedure Clear;
  end;

  ImaxBusAdvanced = interface(ImaxBus)
    ['{AB5E6E6D-8B1F-4B63-8B59-8A3B9D8C71B1}']
    procedure EnableStickyNamed(const aName: string; aEnable: boolean);

    // Coalescing configuration
  end;

  TmaxQueuePolicy = record
    MaxDepth: integer;
    Overflow: TmaxOverflow;
    DeadlineUs: Int64;
  end;

  TmaxQueuePreset = (Unspecified, State, Action, ControlPlane);

  ImaxBusQueues = interface
    ['{E55F7B60-9B31-4C80-9B2C-8D1F0E26FF9C}']
    procedure SetPolicyNamed(const aName: string; const aPolicy: TmaxQueuePolicy);
    function GetPolicyNamed(const aName: string): TmaxQueuePolicy;

    // Generic policy configuration
  end;

  TmaxTopicStats = record
    PostsTotal: UInt64;
    DeliveredTotal: UInt64;
    DroppedTotal: UInt64;
    ExceptionsTotal: UInt64;
    MaxQueueDepth: UInt32;
    CurrentQueueDepth: UInt32;
  end;

  // Keep hot counters on separate cache-line-sized slots to reduce write contention.
  TmaxPaddedCounter64 = record
    Value: Int64;
    Pad1: Int64;
    Pad2: Int64;
    Pad3: Int64;
    Pad4: Int64;
    Pad5: Int64;
    Pad6: Int64;
    Pad7: Int64;
  end;

  ImaxBusMetrics = interface
    ['{2C4B91E3-1C0A-4B5C-B8B0-0C1A5C3E6D10}']
    function GetStatsNamed(const aName: string): TmaxTopicStats;

    // Generic statistics
    function GetTotals: TmaxTopicStats;
  end;

  ImaxBusImpl = interface
    ['{B6E03A95-642B-4F6A-AE2E-704F7E7E9A3E}']
    function GetSelf: TObject;
  end;

  PmaxInvocation = ^TmaxInvocation;
  PPmaxInvocation = ^PmaxInvocation;
  TmaxInvocation = record
    State: TObject;
    Previous: PmaxInvocation;
  private
    fPostingTopic: TObject;
    fPostingEpoch: Integer;
  end;

  ImaxSubscriptionState = interface
    ['{65479125-B2D4-44BA-A30F-5827240A4248}']
    function TryEnter(out aFrame: TmaxInvocation): Boolean;
    function WaitForIdle(aTimeoutMs: Cardinal): Boolean;
    procedure Leave;
    procedure Deactivate;
    function IsActive: boolean;
  end;

  TmaxSubscriptionState = class(TInterfacedObject, ImaxSubscriptionState)
  private
    [volatile] fActive: integer;
  protected
    // Posting threads read fActive while a worker keeps changing fInFlight.
    fPad: array[0..15] of Integer;
  private
    [volatile] fInFlight: integer;
    class function InvocationStack: PPmaxInvocation; static;
    function TryAdmit: Boolean; inline;
    procedure Retire; inline;
    procedure SignalIdle;
  public
    constructor Create;
    function TryEnter(out aFrame: TmaxInvocation): Boolean;
    function WaitForIdle(aTimeoutMs: Cardinal): Boolean;
    procedure Leave;
    procedure Deactivate;
    function IsActive: boolean;
  end;

  EmaxInvalidSubscription = class(Exception);

  TmaxDispatchSubscriberKind = (Unknown, Exact, Wildcard);

  TmaxDispatchErrorDetail = record
    ExceptionClassName: string;
    ExceptionMessage: string;
    Topic: string;
    Delivery: TmaxDelivery;
    SubscriberToken: UInt64;
    SubscriberKind: TmaxDispatchSubscriberKind;
    SubscriberIndex: integer;
  end;

  EmaxMainThreadRequired = class(Exception)
  private
    // A single refusal propagates directly. A bulk caller may need to merge it with earlier errors.
    fDetail: TmaxDispatchErrorDetail;
  end;

  EmaxDispatchError = class(Exception)
  private
    fInner: TmaxExceptionList;
    fDetails: TArray<TmaxDispatchErrorDetail>;
  public
    constructor Create(const aInner: TmaxExceptionList); overload;
    constructor Create(const aInner: TmaxExceptionList; const aDetails: TArray<TmaxDispatchErrorDetail>); overload;
    destructor Destroy; override;
    property Inner: TmaxExceptionList read fInner;
    property Details: TArray<TmaxDispatchErrorDetail> read fDetails;
  end;

  TmaxTraceKind = (TraceEnqueue, TraceInvokeStart, TraceInvokeEnd, TraceInvokeError);

  TmaxDispatchTrace = record
    Kind: TmaxTraceKind;
    Topic: string;
    Delivery: TmaxDelivery;
    QueueDepth: UInt32;
    DurationUs: Int64;
    SubscriberToken: UInt64;
    SubscriberIndex: integer;
    ExceptionClassName: string;
    ExceptionMessage: string;
  end;

  TOnAsyncError = reference to procedure(const aTopic: string; const aE: Exception);
  TOnDispatchTrace = reference to procedure(const aTrace: TmaxDispatchTrace);
  TOnMetricSample = reference to procedure(const aName: string; const aStats: TmaxTopicStats);
function maxBus: ImaxBus;
function maxObserverFailureCount: Int64;
procedure maxSetAsyncErrorHandler(const aHandler: TOnAsyncError);
procedure maxSetDispatchTrace(const aHandler: TOnDispatchTrace);
procedure maxSetMetricCallback(const aSampler: TOnMetricSample);
procedure maxSetMetricSampleInterval(aIntervalMs: Cardinal);
procedure maxSetQueuePresetNamed(const aName: string; aPreset: TmaxQueuePreset);
procedure maxSetQueuePresetForType(const aType: PTypeInfo; aPreset: TmaxQueuePreset);
procedure maxSetQueuePresetGuid(const aGuid: TGuid; aPreset: TmaxQueuePreset);
procedure maxSetAsyncScheduler(const aScheduler: IEventNexusScheduler);
function maxGetAsyncScheduler: IEventNexusScheduler;
procedure maxSetMainThreadPolicy(aPolicy: TmaxMainThreadPolicy);

type
  maxSubscribeAttribute = class(TCustomAttribute)
  public
    Name: string;
    Delivery: TmaxDelivery;
    constructor Create(aDelivery: TmaxDelivery); overload;
    constructor Create(const aName: string; aDelivery: TmaxDelivery = TmaxDelivery.Posting); overload;
  end;

procedure AutoSubscribe(const aInstance: TObject);
function AutoSubscribeWaitable(const aInstance: TObject): ImaxSubscription;
procedure AutoUnsubscribe(const aInstance: TObject);

type
  ImaxBusLifetime = interface
    function TryEnter(out aPin: ImaxBus): Boolean;
    procedure Leave(var aPin: ImaxBus);
    function Abandoned: Boolean;
    function Attached: Boolean;
    procedure Close;
  end;

  TmaxTopicFamily = (tfTyped, tfNamed, tfGuid);

  // What a thread still has to do after it leaves the monitor.
  TmaxQueuedStep = record
    Claimed, Traced: Boolean;
    Owner: Integer;
    Trace: TmaxDispatchTrace;
  end;

  TmaxTopicBase = class(TmaxMonitorObject)
  private
    fFamily: TmaxTopicFamily;
    fTypeKey: PTypeInfo;
    fNameKey: string;
    fLifetime: ImaxBusLifetime;
    class var
      fSamplingEnabled: Boolean;
    function TryClaim(out aOwner: Integer): Boolean; inline;
    procedure ReleaseClaim(aOwner: Integer); inline;
    function ClaimOrFlagLocked(out aOwner: Integer): Boolean;
    function FlagOwnerLocked: Boolean;
    procedure RetireLocked(const aStorage: IInterface);
    procedure ResetLocked(out aDiscarded: TmaxProcQueue);
    function OwnsDispatchLocked: Boolean;
    function AdmitQueuedItemLocked(out aDiscarded: TArray<TmaxProc>; aGeneration: PInt64 = nil): Boolean;
    procedure EnqueueAdmittedLocked(const aProc: TmaxProc; var aStep: TmaxQueuedStep);
    procedure EnqueueLocked(const aProc: TmaxProc; var aStep: TmaxQueuedStep);
    procedure FinishEnqueue(const aStep: TmaxQueuedStep);
    procedure FinishDetachedStep(const aStep: TmaxQueuedStep);
    function WithQueueDeadline(const aProc: TmaxProc): TmaxProc;
    function TakeQueued(aOwner: Integer; out aProc: TmaxProc; out aRetired: TArray<IInterface>): Boolean;
    procedure DrainQueue(aOwner: Integer; aPrior: Exception = nil);
    class procedure NotifyTrace(const aTrace: TmaxDispatchTrace); static;
    class procedure ReportAsyncError(const aTopic: string; const aError: Exception); static;
  protected
    const
      cStateBusy = 1;
      cStateAttention = 2;
      cStateFlags = cStateBusy or cStateAttention;
      cStateEpoch = 4;
    var
    fQueue: TmaxProcQueue;
    // Dispatch ownership in the low bits, reset epoch above them. Posting claims and releases it without the monitor.
    // Attention sends the owner through DrainQueue for queued posts or retired subscriber storage.
    [volatile] fState: Integer;
    // Dispatchers whose claim was invalidated by a reset while they were still running.
    fOrphans: Integer;
    fQueueOwner: TThreadID;
    fRetired: TArray<IInterface>;
    fSticky: boolean;
    fPolicy: TmaxQueuePolicy;
    fPolicyExplicit: boolean;
    fPostsTotal: TmaxPaddedCounter64;
    fDeliveredTotal: TmaxPaddedCounter64;
    fDroppedTotal: TmaxPaddedCounter64;
    fExceptionsTotal: TmaxPaddedCounter64;
    fMaxQueueDepth: UInt32;
    fCurrentQueueDepth: UInt32;
    fMetricName: TmaxString;
    fLastMetricSample: UInt64;
    fWarnedHighWater: boolean;
    procedure TouchMetrics;
    procedure CheckHighWater; inline;
  public
    constructor Create;
    destructor Destroy; override;
    procedure SetMetricName(const aName: TmaxString); inline;
    function MetricName: TmaxString; inline;
    function Enqueue(const aProc: TmaxProc): boolean;
    function EnqueueWithDispatchFlag(const aProc: TmaxProc; out aDispatchedInline: boolean): boolean;
    procedure RemoveByTarget(const aTarget: TObject); virtual; abstract;
    // Hands the retained event of a sticky topic to new AutoSubscribe methods.
    procedure ReplayToAttributed(aBus: TObject); virtual;
    class procedure EnterBusy(aMonitor: TObject); static;
    procedure SetSticky(aEnable: boolean); virtual;
    procedure SetPolicy(const aPolicy: TmaxQueuePolicy);
    procedure SetPolicyImplicit(const aPolicy: TmaxQueuePolicy);
    function GetPolicy: TmaxQueuePolicy;
    function HasExplicitPolicy: boolean; inline;
    procedure AddPost; inline;
    function Epoch: Integer; inline;
    procedure AddDelivered(aEpoch, aCount: Integer); inline;
    procedure AddDropped; inline;
    procedure AddException(aEpoch: Integer); inline;
    function GetStats: TmaxTopicStats; inline;
    function IsProcessing: boolean;
    procedure ResetTopic; virtual;
  end;

  TmaxTypedMetricTopic = record
    Key: PTypeInfo;
    Topic: TmaxTopicBase;
  end;

  TmaxNamedMetricTopic = record
    NameKey: TmaxString;
    Topic: TmaxTopicBase;
  end;

  TmaxNamedTypedMetricTopic = record
    NameKey: TmaxString;
    Key: PTypeInfo;
    Topic: TmaxTopicBase;
  end;

  TmaxGuidMetricTopic = record
    Key: TGuid;
    Topic: TmaxTopicBase;
  end;

  ImaxMetricsIndex = interface
    ['{8DCCB2C3-3B63-4E9C-9F01-1F2A0D7D4B3A}']
    function AddTyped(const aKey: PTypeInfo; const aTopic: TmaxTopicBase): ImaxMetricsIndex;
    function AddNamed(const aNameKey: TmaxString; const aTopic: TmaxTopicBase): ImaxMetricsIndex;
    function AddNamedTyped(const aNameKey: TmaxString; const aKey: PTypeInfo; const aTopic: TmaxTopicBase): ImaxMetricsIndex;
    function AddGuid(const aKey: TGuid; const aTopic: TmaxTopicBase): ImaxMetricsIndex;
    function GetStatsForType(const aKey: PTypeInfo): TmaxTopicStats;
    function GetStatsNamed(const aNameKey: TmaxString): TmaxTopicStats;
    function GetStatsGuid(const aKey: TGuid): TmaxTopicStats;
    function GetTotals: TmaxTopicStats;
  end;

  TmaxMetricsIndex = class(TInterfacedObject, ImaxMetricsIndex)
  private
    fTyped: TArray<TmaxTypedMetricTopic>;
    fNamed: TArray<TArray<TmaxNamedMetricTopic>>;
    fNamedTyped: TArray<TmaxNamedTypedMetricTopic>;
    fGuid: TArray<TmaxGuidMetricTopic>;
  public
    constructor CreateEmpty;
    function AddTyped(const aKey: PTypeInfo; const aTopic: TmaxTopicBase): ImaxMetricsIndex;
    function AddNamed(const aNameKey: TmaxString; const aTopic: TmaxTopicBase): ImaxMetricsIndex;
    function AddNamedTyped(const aNameKey: TmaxString; const aKey: PTypeInfo; const aTopic: TmaxTopicBase): ImaxMetricsIndex;
    function AddGuid(const aKey: TGuid; const aTopic: TmaxTopicBase): ImaxMetricsIndex;
    function GetStatsForType(const aKey: PTypeInfo): TmaxTopicStats;
    function GetStatsNamed(const aNameKey: TmaxString): TmaxTopicStats;
    function GetStatsGuid(const aKey: TGuid): TmaxTopicStats;
    function GetTotals: TmaxTopicStats;
  end;

  TmaxTypeTopicDict = TObjectDictionary<PTypeInfo, TmaxTopicBase>;
  TmaxNameTopicDict = TObjectDictionary<TmaxString, TmaxTopicBase>;
  TmaxNameTypeTopicDict = TObjectDictionary<TmaxString, TObjectDictionary<PTypeInfo, TmaxTopicBase>>;
  TmaxGuidTopicDict = TObjectDictionary<TGuid, TmaxTopicBase>;
  TmaxBoolDictOfTypeInfo = TDictionary<PTypeInfo, boolean>;
  TmaxBoolDictOfString = TDictionary<TmaxString, boolean>;
  TmaxPresetDictOfTypeInfo = TDictionary<PTypeInfo, TmaxQueuePreset>;
  TmaxPresetDictOfString = TDictionary<TmaxString, TmaxQueuePreset>;
  TmaxPresetDictOfGuid = TDictionary<TGuid, TmaxQueuePreset>;
  TmaxSubList = TList<ImaxSubscription>;
  TmaxAutoSubDict = TObjectDictionary<TObject, TmaxSubList>;

  TmaxSubscriptionToken = uInt64;

  TNamedWildcardSubscriber = record
    Pattern: TmaxString;
    Prefix: TmaxString;
    PrefixLen: integer;
    Handler: TmaxProc;
    Mode: TmaxDelivery;
    Token: TmaxSubscriptionToken;
    State: ImaxSubscriptionState;
    StateObj: TmaxSubscriptionState;
  end;

  TmaxWeakTarget = record
    Raw: TObject;
    Generation: UInt32;
    StateRef: Pointer;
    // An access violation counts as an ordinary handler error instead of removing the subscriber.
    ReportFaults: Boolean;
    class function Create(const aObj: TObject): TmaxWeakTarget; static;
    class function CreateStrong(const aObj: TObject): TmaxWeakTarget; static;
    function AutoRemoveOnFault: boolean;
    function Matches(const aObj: TObject): boolean;
    function IsAlive: boolean;
  end;

  TLaneItem<t> = record
    Value: t;
    // Tells the poster's rejections from those of other posts and of sticky replays.
    Post: Integer;
    // The subscriber's place in the list of that post.
    Index: Integer;
  end;

  TLaneChunk<t> = class
  private
    fItems: TArray<TLaneItem<t>>;
    fNext: TLaneChunk<t>;
    [volatile] fCount: Integer;
  protected
    // Keep the producer's count and the consumer's cursor on separate cache lines.
    fPad: array[0..15] of Integer;
    [volatile] fTaken: Integer;
  end;

  // Values wait here for one Async or Parallel subscriber. Producers and Close hold the topic monitor, TryTake does not.
  // One Async worker owns the lane at a time. Parallel workers hold the monitor while they take a value.
  TLaneQueue<t> = class(TInterfacedObject)
  private
    const
      cFirstCapacity = 4;
      cKeptCapacity = 64;
      cMaxCapacity = 256;
    var
    fHandler: TmaxProcOf<t>;
    fMode: TmaxDelivery;
    fToken: TmaxSubscriptionToken;
    fTarget: TmaxWeakTarget;
    fState: ImaxSubscriptionState;
    fStateObj: TmaxSubscriptionState;
    fEpoch: Integer;
    // Waits in the crew's list or belongs to an Async worker. Either one holds a reference.
    fHeld: Boolean;
    fNextLane: TLaneQueue<t>;
    fNextHeld: TLaneQueue<t>;
    fPreviousHeld: TLaneQueue<t>;
    fTail: TLaneChunk<t>;
    [volatile] fClosed: Integer;
  protected
    // The worker writes the fields below for every item. Keep them off the producer's cache line.
    fPad: array[0..15] of Integer;
  private
    fHead: TLaneChunk<t>;
    fItem: Integer;
    procedure AppendLocked(const aValue: t; aPost, aIndex: Integer);
    procedure MoveItemTo(var aItem: TLaneItem<t>);
    procedure CloseLocked(var aReleased: TArray<t>);
    procedure RewindLocked;
    function HasMore: Boolean; inline;
    function TryTake(aMonitor: TObject): Boolean;
    procedure ReleaseItem; inline;
  public
    destructor Destroy; override;
  end;

  TTypedSubscriber<t> = record
    Handler: TmaxProcOf<t>;
    Mailbox: ImaxMailbox;
    MailboxCoalesceKeyOf: TmaxKeyFunc<t>;
    MailboxInternal: ImaxBusMailbox;
    Mode: TmaxDelivery;
    Token: TmaxSubscriptionToken;
    Target: TmaxWeakTarget;
    State: ImaxSubscriptionState;
    StateObj: TmaxSubscriptionState;
    // Set for Async and Parallel bus delivery.
    Lane: TLaneQueue<t>;
    LaneRef: IInterface;
    // Comes from AutoSubscribe and follows every explicit subscriber.
    Attributed: Boolean;
  end;

  TmaxAutoBridgeEntry = class
  public
    Family: TmaxTopicFamily;
    Token: TmaxSubscriptionToken;
    ParamType: PTypeInfo;
    NameKey: TmaxString;
    GuidKey: TGuid;
    MethodPtr: TMethod;
    ParamFlags: TParamFlags;
    Mode: TmaxDelivery;
    State: ImaxSubscriptionState;
    StateObj: TmaxSubscriptionState;
    Target: TmaxWeakTarget;
    constructor Create(aFamily: TmaxTopicFamily; aToken: TmaxSubscriptionToken; const aParamType: PTypeInfo;
      const aNameKey: TmaxString; const aGuidKey: TGuid; const aMethodPtr: TMethod; aMode: TmaxDelivery;
      const aState: ImaxSubscriptionState; const aStateObj: TmaxSubscriptionState; const aTarget: TObject);
  end;

  TmaxAutoBridgeSnapshot = record
    MethodPtr: TMethod;
    ParamFlags: TParamFlags;
    Mode: TmaxDelivery;
    State: ImaxSubscriptionState;
    StateObj: TmaxSubscriptionState;
    Target: TmaxWeakTarget;
  end;

  // A waiting coalesced event with the receivers of its own post.
  TPendingEvent<t> = record
    Order: Int64;
    Value: t;
    Subs: TArray<TTypedSubscriber<t>>;
  end;

  // A dispatcher may still read a replaced array without holding a reference.
  TRetiredSubscribers<t> = class(TInterfacedObject)
  private
    fSubs: TArray<TTypedSubscriber<t>>;
  end;

  // Shares the waiting lanes of one topic between a few scheduled workers. The topic monitor guards the list.
  TLaneCrew<t> = class(TInterfacedObject)
  private
    const
      cMinLimit = 8;
      cReplay = -1;
    var
    [volatile] fFirst: TLaneQueue<t>;
    fLast: TLaneQueue<t>;
    // Every lane that holds values or belongs to a worker, even after its subscriber left the topic.
    fHeldLanes: TLaneQueue<t>;
    fPosts: Integer;
    fLimit: Integer;
    fWorkers: Integer;
    // One worker at a time looks for work: a scheduled one that did not start yet, or an idle one that still spins.
    [volatile] fSearching: Integer;
    [volatile] fClosed: Integer;
    procedure LinkLocked(aLane: TLaneQueue<t>);
    procedure AppendLocked(aLane: TLaneQueue<t>; const aValue: t; aPost, aIndex: Integer);
    procedure HoldLocked(aLane: TLaneQueue<t>);
    procedure UnholdLocked(aLane: TLaneQueue<t>);
    function NextPostLocked: Integer;
    function GrantLocked: Boolean;
    function TakeLocked(aMonitor: TObject; var aItem: TLaneItem<t>): TLaneQueue<t>;
    function ReturnLocked(aLane: TLaneQueue<t>): Boolean;
    procedure CloseLocked(var aReleased: TArray<t>);
    procedure ReleaseLanes;
  public
    constructor Create;
    destructor Destroy; override;
  end;

  // The Main and Background callbacks of one post.
  IDeferredBatch = interface
    procedure Invoke(aIndex: Integer);
    // Runs the batch from aIndex and then the batches that wait behind it.
    procedure Continue(aIndex: Integer);
    // False when a scheduled callback continues later.
    function RunItems(aIndex: Integer): Boolean;
    procedure RaiseErrors;
  end;

  TTypedTopic<t> = class(TmaxTopicBase)
  private type
    TValueMethod = procedure(aValue: t) of object;
    TReferenceMethod = procedure(const [ref] aValue: t) of object;
  private
    fDeferredActive: boolean;
    fDeferredEpoch: Integer;
    fDeferredBatches: TQueue<IDeferredBatch>;
    fCrew: TLaneCrew<t>;
    fCrewRef: IInterface;
    // The bus registry version that the attributed subscribers in fSubs reflect.
    [volatile] fAttributedVersion: Integer;
    // Replaced, never edited. The claim owner reads it without a reference.
    fSubs: TArray<TTypedSubscriber<t>>;
    // Detach the single cached slot under the monitor and finalize its contents after unlock.
    fLast: TArray<t>;
    fStickyFast: integer;
    [volatile] fHasDeferredFast: integer;
    fAsyncOnly: boolean;
    fCoalesceFast: integer;
    fCoalesceEpoch: Int64;
    fKeyFunc: TmaxKeyFunc<t>;
    fWindowUs: integer;
    fPending: TDictionary<TmaxString, TPendingEvent<t>>;
    // Orders of selectors running outside the topic monitor, oldest first.
    fSelecting: TList<Int64>;
    fPendingOrder: Int64;
    fFlushScheduled: boolean;
    fNextToken: TmaxSubscriptionToken;
    function AllowsDirect(aVersion: Integer): Boolean; inline;
    function DetachSubscribersLocked: TArray<TTypedSubscriber<t>>;
    procedure ReplaceSubsLocked(const aSubs: TArray<TTypedSubscriber<t>>);
    function HasDeferredLocked(const aSubs: TArray<TTypedSubscriber<t>>): Boolean;
    procedure AttachLaneLocked(var aSub: TTypedSubscriber<t>);
    function NextTokenLocked: TmaxSubscriptionToken;
    function FindAttributedLocked(aState: TmaxSubscriptionState; aFrom: Integer = 0): Integer;
    function NewAttributedLocked(const aEntry: TmaxAutoBridgeSnapshot): TTypedSubscriber<t>;
    function AdoptAttributedLocked(const aEntries: TArray<TmaxAutoBridgeSnapshot>;
      aVersion: Integer): TArray<TTypedSubscriber<t>>;
    function RegisterSubscriber(const aHandler: TmaxProcOf<t>; aMode: TmaxDelivery; const aTarget: TObject;
      aTrackWeakTarget: Boolean; const aMailbox: ImaxMailbox;
      const aMailboxInternal: ImaxBusMailbox; const aMailboxCoalesceKeyOf: TmaxKeyFunc<t>): TTypedSubscriber<t>;
    procedure PruneDeadLocked;
    function DetachPendingLocked: TDictionary<TmaxString, TPendingEvent<t>>;
    function TakePendingLocked(aEpoch: Int64; out aEvents: TArray<TPendingEvent<t>>): Boolean;
    class procedure SortPending(var aEvents: TArray<TPendingEvent<t>>); static;
    function QueueFlush(aEpoch: Int64; const aProc: TmaxProc; out aEvents: TArray<TPendingEvent<t>>): Boolean;
    procedure CompleteSelection(aEpoch: Int64; const aPending: TPendingEvent<t>; const aKey: TmaxString;
      aReady: Boolean; out aSchedule: Boolean);
    function SelectPending(const aEvent: t; const aSubs: TArray<TTypedSubscriber<t>>; aSnapshot: Boolean;
      out aEpoch: Int64; out aWindowUs: Integer; out aSchedule: Boolean): Boolean;
  public
    constructor Create;
    function Add(const aHandler: TmaxProcOf<t>; aMode: TmaxDelivery; out aState: ImaxSubscriptionState;
      const aTarget: TObject = nil; aTrackWeakTarget: boolean = True; const aMailbox: ImaxMailbox = nil;
      const aMailboxInternal: ImaxBusMailbox = nil; const aMailboxCoalesceKeyOf: TmaxKeyFunc<t> = nil): TmaxSubscriptionToken;
    procedure RemoveByToken(aToken: TmaxSubscriptionToken);
    function Snapshot: TArray<TTypedSubscriber<t>>;
    // Both keep a sticky event in the same step. A new subscriber gets it either from the list or as a replay.
    function CacheAndSnapshot(const aEvent: t): TArray<TTypedSubscriber<t>>;
    function SnapshotAndTryBeginDirectDispatch(const aEvent: t; out aSubs: TArray<TTypedSubscriber<t>>; out aOwner: Integer): boolean;
    function EnqueueDeferredBatch(const aBatch: IDeferredBatch; out aEpoch: Integer): boolean;
    function CompleteDeferredBatch(aEpoch: Integer; out aNextBatch: IDeferredBatch): boolean;
    procedure RemoveByTarget(const aTarget: TObject); override;
    procedure ReplayToAttributed(aBus: TObject); override;
    procedure SetSticky(aEnable: boolean); override;
    procedure ResetTopic; override;
    procedure CacheLocked(const aEvent: t; var aPrevious: t);
    function TryGetCached(out aEvent: t): boolean;
    function HasDeferredSubscribers: boolean;
    procedure SetCoalesce(const aKeyOf: TmaxKeyFunc<t>; aWindowUs: integer);
    function HasCoalesce: boolean;
    function AddPending(const aEvent: t; const aSubs: TArray<TTypedSubscriber<t>>; out aEpoch: Int64;
      out aWindowUs: Integer): Boolean;
    function PopAllPendingForEpoch(aEpoch: Int64; out aEvents: TArray<TPendingEvent<t>>): boolean;
    destructor Destroy; override;
  end;

  type
    TmaxBus = class;

    TDeferredDispatchItem<T> = record
      Subscriber: TTypedSubscriber<T>;
      SubscriberIndex: Integer;
      Value: T;
    end;

    TMailboxTypedDispatchItem<T> = class(TInterfacedObject, ImaxMailboxWorkItem, ImaxMailboxAdmission)
    private
      fGeneration: Int64;
      fHandler: TmaxProcOf<T>;
      fOwner: TObject;
      fLifetime: ImaxBusLifetime;
      fState: ImaxSubscriptionState;
      fToken: TmaxSubscriptionToken;
      fTopic: TTypedTopic<T>;
      fValue: T;
    public
      constructor Create(const aOwner: TObject; aGeneration: Int64; const aTopic: TTypedTopic<T>;
      const aHandler: TmaxProcOf<T>; const aValue: T; aToken: TmaxSubscriptionToken;
        const aState: ImaxSubscriptionState);
      function CanEnqueue: Boolean;
      function ShouldPurge(const aOwner: TObject; aGeneration: Int64): Boolean;
      function Invoke: Boolean;
    end;

    TDeferredBatchRunner<T> = class(TInterfacedObject, IDeferredBatch)
    private
      fEpoch: Integer;
      fBus: TmaxBus;
      fItems: TArray<TDeferredDispatchItem<T>>;
      fRaiseMainThreadRequired: boolean;
      fRefused: Boolean;
      fReplay: Boolean;
      fTopic: TTypedTopic<T>;
      fTopicName: TmaxString;
      fErrors: TmaxExceptionList;
      fErrorDetails: TArray<TmaxDispatchErrorDetail>;
      function CaptureError(aIndex: Integer; aError: Exception): Boolean;
      procedure RecordResult(aSuccess: Boolean);
      procedure Advance;
      procedure Invoke(aIndex: Integer);
      procedure RaiseErrors;
      function NextLive(aIndex: Integer): Integer;
      function RunItem(aIndex: Integer; aPosting: Boolean): Boolean;
      function RunSegment(aIndex: Integer; aPosting: Boolean): Boolean;
      function RunItems(aIndex: Integer): Boolean;
    public
      constructor Create(const aBus: TmaxBus; const aTopicName: TmaxString; const aTopic: TTypedTopic<T>;
        const aItems: TArray<TDeferredDispatchItem<T>>; aRaiseMainThreadRequired: boolean);
      destructor Destroy; override;
      procedure Continue(aIndex: Integer);
    end;

    IAsyncRunner = interface
      procedure Submit(aPost: Integer);
      procedure Wake;
      procedure Run(aHandoff: PInteger; aScheduler: Pointer);
    end;

    // What a thread still has to do for a replay after it leaves the topic monitor.
    TPendingReplay = record
      Runner: IAsyncRunner;
      Queued: Boolean;
      Step: TmaxQueuedStep;
    end;

    // Runs the workers of one crew. Several workers may share it, so it keeps no state of a single run.
    TCrewRunner<T> = class(TInterfacedObject, IAsyncRunner)
    private
      const
        cQuantumMs = 15;
        cSpins = 64;
      var
      fBus: TmaxBus;
      fCrew: TLaneCrew<T>;
      fCrewRef: IInterface;
      fLifetime: ImaxBusLifetime;
      fTopic: TTypedTopic<T>;
      fTopicName: TmaxString;
      procedure Deliver(aLane: TLaneQueue<T>; const aItem: TLaneItem<T>);
      function Search(aLane: TLaneQueue<T>; var aSearching: Boolean): Boolean;
      function SwitchLane(var aLane: TLaneQueue<T>; var aItem: TLaneItem<T>; var aSearching: Boolean): Boolean;
      function Next(var aLane: TLaneQueue<T>; var aItem: TLaneItem<T>; var aSearching: Boolean): Boolean;
      procedure Work(var aLane: TLaneQueue<T>; aHandoff: PInteger; aScheduler: Pointer);
      procedure Pause(var aLane: TLaneQueue<T>);
      procedure Wake;
      function TryGrant: Boolean;
      function DropLocked(out aLane: TLaneQueue<T>; var aItem: TLaneItem<T>): Boolean;
      procedure ReleaseLost(aLane: TLaneQueue<T>; var aItem: TLaneItem<T>);
      function Reject(aError: Exception; aPost: Integer; var aFailure: EmaxDispatchError): Boolean;
      function SubmitOnce: Boolean;
    public
      constructor Create(aBus: TmaxBus; const aTopicName: TmaxString; aTopic: TTypedTopic<T>);
      procedure Submit(aPost: Integer);
      procedure Run(aHandoff: PInteger; aScheduler: Pointer);
    end;

  TNamedSubscriber = record
    Handler: TmaxProc;
    Mailbox: ImaxMailbox;
    MailboxInternal: ImaxBusMailbox;
    Mode: TmaxDelivery;
    Token: TmaxSubscriptionToken;
    Target: TmaxWeakTarget;
    State: ImaxSubscriptionState;
    StateObj: TmaxSubscriptionState;
  end;

  TNamedTopic = class;

  TmaxBus = class(TInterfacedObject, ImaxBus, ImaxBusAdvanced, ImaxBusQueues, ImaxBusMetrics, ImaxBusImpl)
  private
    type
      TInvokeTrace = record
        Event: TmaxDispatchTrace;
        Started: Int64;
        procedure Start(const aTopic: string; aMode: TmaxDelivery; aToken: UInt64; aIndex: Integer);
        procedure Finish(aError: Exception = nil);
      end;
      TTypedDispatch = record
        Delivered: Integer;
        MailboxAccepted, MailboxRejected, DeferredAccepted, RaiseMainThreadRequired: Boolean;
        Errors: TmaxExceptionList;
        Details: TArray<TmaxDispatchErrorDetail>;
      end;
      TNamedRegistration = record
        Topic: TNamedTopic;
        Subscriber: TNamedSubscriber;
      end;
      TNamedDispatch = record
        Topic: TNamedTopic;
        Metric: TmaxString;
        Accepted, MailboxAccepted, MailboxRejected: Boolean;
        Errors: TmaxExceptionList;
        Details: TArray<TmaxDispatchErrorDetail>;
      end;
      TPostStatus = record
        HasInline, HasDeferred, HasLive, Coalesced: Boolean;
      end;
      TTopicSettings = record
        Key: PTypeInfo;
        Guid: TGuid;
        Name, Metric: TmaxString;
        Sticky: Boolean;
        Family: TmaxTopicFamily;
      end;
  private
    const
      cHotTopicMask = 63;
    var
    fAsync: IEventNexusScheduler;
    fSettingsVersion: Integer;
    fLifetime: ImaxBusLifetime;
	    fTypedLock: TmaxMonitorObject;
	    fNamedLock: TmaxMonitorObject;
	    fNamedTypedLock: TmaxMonitorObject;
	    fGuidLock: TmaxMonitorObject;
	    fNamedWildcardLock: TmaxMonitorObject;
	    fConfigLock: TLightweightMREW;
	    fMetricsLock: TLightweightMREW;
	    fMetricsIndex: ImaxMetricsIndex;
	    fTyped: TmaxTypeTopicDict;
	    fNamed: TmaxNameTopicDict;
	    fNamedTyped: TmaxNameTypeTopicDict;
		    fGuid: TmaxGuidTopicDict;
	    fStickyTypes: TmaxBoolDictOfTypeInfo;
	    fStickyNames: TmaxBoolDictOfString;
	    fPresetTypes: TmaxPresetDictOfTypeInfo;
	    fPresetNames: TmaxPresetDictOfString;
	    fPresetGuids: TmaxPresetDictOfGuid;
	    fNamedWildcardSubs: TArray<TNamedWildcardSubscriber>;
	    fNamedWildcardNextToken: TmaxSubscriptionToken;
		    fAutoSubsLock: TmaxMonitorObject;
		    fAutoSubs: TmaxAutoSubDict;
        fAutoBridgeLock: TmaxMonitorObject;
        fAutoBridgeSubs: TObjectList<TmaxAutoBridgeEntry>;
        [volatile] fAutoBridgeCount: integer;
        [volatile] fAutoBridgeVersion: Integer;
        fAutoBridgeNextToken: TmaxSubscriptionToken;
        fDelayedPostEpoch: Int64;
        fMailboxClearActive: Integer;
        fMailboxGeneration: Int64;
        fMailboxLock: TmaxMonitorObject;
        fMailboxes: TList<ImaxMailboxReference>;
        // Topics live as long as the bus and never change type, so one pointer is a complete cache entry.
        fTypedHot: array[0..cHotTopicMask] of TmaxTopicBase;
        fGuidHot: array[0..cHotTopicMask] of TmaxTopicBase;
        // Our own ImaxBus reference, not counted.
        fSelfRef: Pointer;
			    fMainThreadId: TThreadID;
    function PinOwner(aExistingPins: Integer; out aPin: ImaxBus): Boolean;
    procedure UnpinOwner(var aPin: ImaxBus);
    function Guarded(const aHandler: TmaxProc): TmaxProc;
    class function DispatchErrorDetail(const aTopic: TmaxString; aMode: TmaxDelivery; aToken: TmaxSubscriptionToken;
      aSubscriberKind: TmaxDispatchSubscriberKind; aSubscriberIndex: Integer; const aException: Exception): TmaxDispatchErrorDetail; static;
    class procedure AddDispatchError(const aDetail: TmaxDispatchErrorDetail; var aErrors: TmaxExceptionList;
      var aDetails: TArray<TmaxDispatchErrorDetail>); overload; static;
    class procedure AddDispatchError(const aDetail: TmaxDispatchErrorDetail; var aFailure: EmaxDispatchError); overload; static;
    procedure DispatchSubscriber(const aTopic: TmaxString; aDelivery: TmaxDelivery;
      const aHandler, aOnException: TmaxProc; aReplayOwner: TmaxTopicBase = nil);
    class procedure InvokeDelivery(const aTopic: TmaxString; aDelivery: TmaxDelivery;
      const aHandler, aOnException: TmaxProc; aContainFailure: Boolean); static;
    function DeferredDelivery(const aTopic: TmaxString; aDelivery: TmaxDelivery;
      const aHandler, aOnException: TmaxProc): TmaxProc;
			    class function WildcardPrefixMatches(const aPrefix: TmaxString; const aName: TmaxString): boolean; static;
			    class function TryParseWildcardPattern(const aPattern: TmaxString; out aPrefix: TmaxString): boolean; static;
			    class procedure MergeDispatchError(const aSource: EmaxDispatchError; var aErrors: TmaxExceptionList;
			      var aDetails: TArray<TmaxDispatchErrorDetail>); overload; static;
    class procedure MergeDispatchError(aSource, aTarget: EmaxDispatchError); overload; static;
    class procedure RaiseBulkFailure(aError: Exception; aErrors: TmaxExceptionList;
      var aDetails: TArray<TmaxDispatchErrorDetail>); static;
    class function HotTopicSlot(aKey: PTypeInfo): Integer; static; inline;
          class function ResolveNamedOfPreset(const aPresetNames: TmaxPresetDictOfString;
            const aPresetTypes: TmaxPresetDictOfTypeInfo; const aNameKey: TmaxString;
            const aTypeKey: PTypeInfo): TmaxQueuePreset; static;
          function GuidForType(const aTypeKey: PTypeInfo): TGuid;
          function CurrentMailboxGeneration: Int64;
          procedure RegisterMailbox(const aMailbox: ImaxBusMailbox);
          function SnapshotMailboxes: TArray<ImaxBusMailbox>;
			    function AddNamedWildcard(const aPattern: TmaxString; const aPrefix: TmaxString; const aHandler: TmaxProc;
			      aMode: TmaxDelivery; out aState: ImaxSubscriptionState): TmaxSubscriptionToken;
			    procedure RemoveNamedWildcardByToken(aToken: TmaxSubscriptionToken);
			    function SnapshotNamedWildcardMatches(const aName: TmaxString): TArray<TNamedWildcardSubscriber>;
    function AddAutoBridgeSubscription(aParam: TRttiParameter; aAttribute: maxSubscribeAttribute;
      const aMethodPtr: TMethod; aPending: TObjectList<TmaxAutoBridgeEntry>): ImaxSubscription;
          procedure PublishAttributed(aPending: TObjectList<TmaxAutoBridgeEntry>);
          procedure RemoveAutoBridgeByToken(aToken: TmaxSubscriptionToken);
    function MatchAttributed(aFamily: TmaxTopicFamily; aKey: PTypeInfo; const aName: TmaxString; const aGuid: TGuid;
      out aVersion: Integer): TArray<TmaxAutoBridgeSnapshot>;
    function HasAttributed(aFamily: TmaxTopicFamily; aKey: PTypeInfo; const aName: TmaxString;
      const aGuid: TGuid): Boolean;
    procedure SyncAttributed<t>(aTopic: TTypedTopic<t>);
    procedure AdoptAttributed<t>(aTopic: TTypedTopic<t>; const aEntries: TArray<TmaxAutoBridgeSnapshot>;
      aVersion: Integer);
    function FindTopic(const aSettings: TTopicSettings): TmaxTopicBase;
    procedure ReplayToInstance(aInstance: TObject);
          procedure DescribeAutoBridgeDispatch(const aSnapshots: TArray<TmaxAutoBridgeSnapshot>;
            out aHasInline, aHasDeferred: boolean);
          function DeliveryRunsInline(aDelivery: TmaxDelivery): boolean;
    function MainThreadRefused: Boolean;
          class function HasLiveTypedSubscribers<t>(const aTopic: TTypedTopic<t>): boolean; static;
          procedure DispatchTypedSubscribers<t>(const aTopicName: TmaxString; const aTopic: TTypedTopic<t>;
            const aSubs: TArray<TTypedSubscriber<t>>;
    const aValue: t; aRaiseMainThreadRequired: boolean); overload;
          procedure DispatchTypedSubscribers<t>(const aTopicName: TmaxString; const aTopic: TTypedTopic<t>;
            const aSubs: TArray<TTypedSubscriber<t>>;
    const aValue: t; aRaiseMainThreadRequired: boolean;
            out aAnyAccepted, aMailboxAccepted: Boolean); overload;
    function TryPostMailboxTypedDispatchItem<t>(aTopic: TTypedTopic<t>; const aSub: TTypedSubscriber<t>;
      const aValue: t; var aRejected: Boolean): Boolean;
          function TryPostTypedWithMailboxOutcome<t>(const aEvent: t; out aMailboxAccepted: Boolean): Boolean;
          function TryPostNamedOfWithMailboxOutcome<t>(const aName: TmaxString; const aEvent: t;
            out aMailboxAccepted: Boolean): Boolean;
          function TryPostGuidOfWithMailboxOutcome<t>(const aEvent: t; out aMailboxAccepted: Boolean): Boolean;
    function QueuePayload<t>(aTopic: TTypedTopic<t>; const aMetric: TmaxString;
      const aEvent: t; out aQueued: Boolean): Boolean;
    function DeliverPayload<t>(aTopic: TTypedTopic<t>; const aMetric: TmaxString; const aEvent: t;
      out aMailboxAccepted: Boolean): Boolean;
    function DescribePost<t>(aTopic: TTypedTopic<t>; const aAutoSubs: TArray<TmaxAutoBridgeSnapshot>): TPostStatus;
    function ClassifyPost(const aStatus: TPostStatus; aAccepted, aMailboxAccepted: Boolean): TmaxPostResult;
    function FindTypedTopic<t>(aKey: PTypeInfo; aUseCache: Boolean): TTypedTopic<t>;
    function PublishTypedPayload<t>(const aEvent: t;
      out aMailboxAccepted: Boolean): Boolean;
    function FindGuidTopic<t>(const aGuid: TGuid; aUseCache: Boolean): TTypedTopic<t>;
    function PublishGuidPayload<t>(const aEvent: t;
      out aMailboxAccepted: Boolean): Boolean;
    function FindNamedTypedTopic<t>(const aName: TmaxString): TTypedTopic<t>;
    function PublishNamedTypedPayload<t>(const aName: TmaxString; const aEvent: t;
      out aMailboxAccepted: Boolean): Boolean;
    function FindNamedTopic(const aName: TmaxString): TNamedTopic;
    function ResolveNamedPost(const aName: TmaxString; aHasWildcard: Boolean): TNamedTopic;
    procedure PostNamedMailbox(var aDispatch: TNamedDispatch; const aSub: TNamedSubscriber);
    function InvokeNamedSubscriber(aTopic: TNamedTopic; const aSub: TNamedSubscriber;
      aKind: TmaxDispatchSubscriberKind; aIndex: Integer): Boolean;
    function NamedHandler(aTopic: TNamedTopic; aSub: TNamedSubscriber;
      aKind: TmaxDispatchSubscriberKind; aIndex: Integer): TmaxProc;
    procedure DispatchNamedSubscriber(var aDispatch: TNamedDispatch; const aSub: TNamedSubscriber;
      aKind: TmaxDispatchSubscriberKind; aIndex: Integer);
    procedure DispatchNamedSnapshot(var aDispatch: TNamedDispatch; const aSubs: TArray<TNamedSubscriber>;
      const aWildcards: TArray<TNamedWildcardSubscriber>);
    function PublishNamed(const aName: TmaxString): TmaxPostResult;
    function EnterTypedSubscriber<t>(const aTopic: TTypedTopic<t>; const aSub: TTypedSubscriber<t>; out aFrame: TmaxInvocation): Boolean;
    class procedure InvokeTraced<t>(const aTopicName: TmaxString; aMode: TmaxDelivery; aToken: TmaxSubscriptionToken;
      const aHandler: TmaxProcOf<t>; const aValue: t; aIndex: Integer); static;
    class procedure RecordPostingFault<t>(const aTopicName: TmaxString; aTopic: TTypedTopic<t>;
      const aSub: TTypedSubscriber<t>; aIndex: Integer; aError: Exception; aRaiseMainThreadRequired: Boolean;
      aEpoch: Integer; var aFailure: EmaxDispatchError); static;
    function InvokePosting<t>(const aTopicName: TmaxString; aTopic: TTypedTopic<t>;
      const aSubs: TArray<TTypedSubscriber<t>>; const aValue: t; aRaiseMainThreadRequired: Boolean;
      var aFailure: EmaxDispatchError): Integer;
    function TryPostDirect<t>(aTopic: TTypedTopic<t>; const aEvent: t; out aAccepted, aMailboxAccepted: Boolean): Boolean;
    function TryPostAsyncOnly<t>(aTopic: TTypedTopic<t>; const aEvent: t; out aAccepted: Boolean): Boolean;
    procedure PostToLanes<t>(const aTopicName: TmaxString; aTopic: TTypedTopic<t>;
      const aSubs: TArray<TTypedSubscriber<t>>; const aValue: t; var aDispatch: TTypedDispatch);
    function AppendLanesLocked<t>(aTopic: TTypedTopic<t>; const aSubs: TArray<TTypedSubscriber<t>>;
      const aValue: t; var aPost: Integer): Boolean;
    function AppendAsyncLocked<t>(const aTopicName: TmaxString; aTopic: TTypedTopic<t>;
      const aSubs: TArray<TTypedSubscriber<t>>; const aValue: t; var aPost: Integer): IAsyncRunner;
    function StartDeferredBatch<t>(const aTopicName: TmaxString; const aTopic: TTypedTopic<t>;
      const aItems: TArray<TDeferredDispatchItem<t>>; var aDispatch: TTypedDispatch): Boolean;
    class function DeferredItems<t>(const aSubs: TArray<TTypedSubscriber<t>>; const aValue: t;
      aLimit: Integer): TArray<TDeferredDispatchItem<t>>; static;
    procedure CollectDeferred<t>(const aTopicName: TmaxString; const aTopic: TTypedTopic<t>;
      const aSubs: TArray<TTypedSubscriber<t>>; const aValue: t; var aDispatch: TTypedDispatch);
    procedure RunCoalesceFlush(const aScheduled: TmaxProc; aWindowUs: Integer);
    function SnapshotNamedTypedTopics: TArray<TmaxTopicBase>;
    procedure ResetTopics;
    procedure RefreshSettings(aTopic: TmaxTopicBase; aIncludePolicy: Boolean);
    procedure ResetNamedWildcardTopics;
    function TopicSettings(aKey: PTypeInfo): TTopicSettings;
    function GuidSettings(aKey: PTypeInfo): TTopicSettings;
    function NamedSettings(const aName: TmaxString; aKey: PTypeInfo): TTopicSettings;
    procedure ConfigureTopic(aTopic: TmaxTopicBase; const aSettings: TTopicSettings);
    function RequireMailbox(const aMailbox: ImaxMailbox): ImaxBusMailbox;
    procedure ReplayLocked<t>(aTopic: TTypedTopic<t>; const aMetric: TmaxString;
      const aSubs: TArray<TTypedSubscriber<t>>; aRemoveOnFault: Boolean; out aReplay: TPendingReplay);
    procedure FinishReplay(aTopic: TmaxTopicBase; const aReplay: TPendingReplay);
    function ReplayStep<t>(aTopic: TTypedTopic<t>; const aMetric: TmaxString;
      const aSubs: TArray<TTypedSubscriber<t>>; const aValue: t; aRemoveOnFault: Boolean): TmaxProc;
    procedure Replay<t>(aTopic: TTypedTopic<t>; const aMetric: TmaxString; aSub: TTypedSubscriber<t>;
      aValue: t; aRemoveOnFault: Boolean);
    procedure ReplayDeferred<t>(aTopic: TTypedTopic<t>; const aMetric: TmaxString;
      const aSubs: TArray<TTypedSubscriber<t>>; const aValue: t);
    function AttachMailbox<t>(aTopic: TTypedTopic<t>; const aMailbox: ImaxMailbox; const aInternal: ImaxBusMailbox;
      const aHandler: TmaxProcOf<t>; const aKeyOf: TmaxKeyFunc<t>): ImaxSubscription;
    function SubscribeHandler<t>(aTopic: TTypedTopic<t>; const aMetric: TmaxString; const aHandler: TmaxProcOf<t>;
      aMode: TmaxDelivery; aTarget: TObject; aTrackWeakTarget, aRemoveOnFault: Boolean): ImaxSubscription;
    function SubscribeObjectHandler<t>(aTopic: TTypedTopic<t>; const aMetric: TmaxString; const aHandler: TmaxObjProcOf<t>;
      aMode: TmaxDelivery; aTrackWeakTarget: Boolean): ImaxSubscription;
    function EnsureTypedLocked<t>(const aSettings: TTopicSettings; out aCreated: Boolean): TTypedTopic<t>;
    function EnsureGuidLocked<t>(const aSettings: TTopicSettings; out aCreated: Boolean): TTypedTopic<t>;
    function EnsureNamedTypedLocked<t>(const aSettings: TTopicSettings; out aCreated: Boolean): TTypedTopic<t>;
    function PrepareNamed(const aName: TmaxString; const aHandler: TmaxProc; aMode: TmaxDelivery;
      aTarget: TObject; out aRegistration: TNamedRegistration): ImaxSubscription;
    procedure PublishNamedSubscription(const aRegistration: TNamedRegistration);
    function EnsureNamedLocked(const aSettings: TTopicSettings; out aCreated: Boolean): TNamedTopic;
          function SubscribeTypedObjInternal<t>(const aHandler: TmaxObjProcOf<t>; aMode: TmaxDelivery;
            aTrackWeakTarget: boolean): ImaxSubscription;
          function SubscribeNamedOfObjInternal<t>(const aName: TmaxString; const aHandler: TmaxObjProcOf<t>;
            aMode: TmaxDelivery; aTrackWeakTarget: boolean): ImaxSubscription;
          function SubscribeGuidOfObjInternal<t: IInterface>(const aHandler: TmaxObjProcOf<t>; aMode: TmaxDelivery;
            aTrackWeakTarget: boolean): ImaxSubscription;
    procedure ScheduleDelaySlice(aDelayMs: Cardinal; aHandle: ImaxDelayedPost; aInvoke: TmaxProc);
          function ScheduleDelayedPost(const aTopic: TmaxString; const aPostProc: TmaxProc; aDelayMs: Cardinal): ImaxDelayedPost;
    function Scheduler: IEventNexusScheduler;
    procedure SetAsyncScheduler(const aAsync: IEventNexusScheduler);
    procedure ScheduleTypedCoalesce<t>(const aTopicName: TmaxString;
      aTopic: TTypedTopic<t>; aEpoch: Int64; aWindowUs: Integer);
		    procedure PublishMetricTypedTopic(const aKey: PTypeInfo; const aTopic: TmaxTopicBase);
		    procedure PublishMetricNamedTopic(const aNameKey: TmaxString; const aTopic: TmaxTopicBase);
		    procedure PublishMetricNamedTypedTopic(const aNameKey: TmaxString; const aKey: PTypeInfo; const aTopic: TmaxTopicBase);
		    procedure PublishMetricGuidTopic(const aKey: TGuid; const aTopic: TmaxTopicBase);
    procedure AutoSubscribeInstance(const aInstance: TObject; const aMembers: TmaxSubList = nil);
    procedure AutoUnsubscribeInstance(const aInstance: TObject);
	  public
	    class function PolicyForPreset(aPreset: TmaxQueuePreset): TmaxQueuePolicy; static;
	    procedure SetQueuePresetForType(const aKey: PTypeInfo; aPreset: TmaxQueuePreset);
	    procedure SetQueuePresetNamed(const aNameKey: TmaxString; aPreset: TmaxQueuePreset);
	    procedure SetQueuePresetGuid(const aGuid: TGuid; aPreset: TmaxQueuePreset);
    function Subscribe<t>(const aHandler: TmaxProcOf<t>; aMode: TmaxDelivery = TmaxDelivery.Posting): ImaxSubscription; overload;
    function Subscribe<t>(const aHandler: TmaxObjProcOf<t>; aMode: TmaxDelivery = TmaxDelivery.Posting): ImaxSubscription; overload;
    function SubscribeIn<t>(const aMailbox: ImaxMailbox; const aHandler: TmaxProcOf<t>): ImaxSubscription; overload;
    function SubscribeIn<t>(const aMailbox: ImaxMailbox; const aHandler: TmaxProcOf<t>;
      const aMailboxCoalesceKeyOf: TmaxKeyFunc<t>): ImaxSubscription; overload;
    function SubscribeStrong<t>(const aHandler: TmaxObjProcOf<t>; aMode: TmaxDelivery = TmaxDelivery.Posting): ImaxSubscription;
	    procedure Post<t>(const aEvent: t);
	    function TryPost<t>(const aEvent: t): boolean; overload;
    function PostResult<t>(const aEvent: t): TmaxPostResult; overload;
    function PostDelayed<t>(const aEvent: t; aDelayMs: Cardinal): ImaxDelayedPost;

	    function SubscribeNamed(const aName: TmaxString; const aHandler: TmaxProc; aMode: TmaxDelivery = TmaxDelivery.Posting): ImaxSubscription;
    function SubscribeNamedIn(const aName: TmaxString; const aMailbox: ImaxMailbox; const aHandler: TmaxProc): ImaxSubscription;
    function SubscribeNamedWildcard(const aPattern: TmaxString; const aHandler: TmaxProc; aMode: TmaxDelivery = TmaxDelivery.Posting): ImaxSubscription;
    procedure PostNamed(const aName: TmaxString);
    function TryPostNamed(const aName: TmaxString): boolean;
    function PostResultNamed(const aName: TmaxString): TmaxPostResult;
    function PostDelayedNamed(const aName: TmaxString; aDelayMs: Cardinal): ImaxDelayedPost;

    function SubscribeNamedOf<t>(const aName: TmaxString; const aHandler: TmaxProcOf<t>; aMode: TmaxDelivery = TmaxDelivery.Posting): ImaxSubscription; overload;
    function SubscribeNamedOfIn<t>(const aName: TmaxString; const aMailbox: ImaxMailbox;
      const aHandler: TmaxProcOf<t>): ImaxSubscription; overload;
    function SubscribeNamedOfIn<t>(const aName: TmaxString; const aMailbox: ImaxMailbox;
      const aHandler: TmaxProcOf<t>; const aMailboxCoalesceKeyOf: TmaxKeyFunc<t>): ImaxSubscription; overload;
    function SubscribeNamedOf<t>(const aName: TmaxString; const aHandler: TmaxObjProcOf<t>; aMode: TmaxDelivery = TmaxDelivery.Posting): ImaxSubscription; overload;
    function SubscribeNamedOfStrong<t>(const aName: TmaxString; const aHandler: TmaxObjProcOf<t>;
      aMode: TmaxDelivery = TmaxDelivery.Posting): ImaxSubscription;
    procedure PostNamedOf<t>(const aName: TmaxString; const aEvent: t);
    function TryPostNamedOf<t>(const aName: TmaxString; const aEvent: t): boolean; overload;
    function PostResultNamedOf<t>(const aName: TmaxString; const aEvent: t): TmaxPostResult; overload;
    function PostDelayedNamedOf<t>(const aName: TmaxString; const aEvent: t; aDelayMs: Cardinal): ImaxDelayedPost;
    procedure PostMany<t>(const aEvents: array of t);
    procedure PostManyNamedOf<t>(const aName: TmaxString; const aEvents: array of t);

    function SubscribeGuidOfIn<t: IInterface>(const aMailbox: ImaxMailbox;
      const aHandler: TmaxProcOf<t>): ImaxSubscription; overload;
    function SubscribeGuidOfIn<t: IInterface>(const aMailbox: ImaxMailbox;
      const aHandler: TmaxProcOf<t>; const aMailboxCoalesceKeyOf: TmaxKeyFunc<t>): ImaxSubscription; overload;
    function SubscribeGuidOf<t: IInterface>(const aHandler: TmaxProcOf<t>; aMode: TmaxDelivery = TmaxDelivery.Posting): ImaxSubscription; overload;
    function SubscribeGuidOf<t: IInterface>(const aHandler: TmaxObjProcOf<t>; aMode: TmaxDelivery = TmaxDelivery.Posting): ImaxSubscription; overload;
    function SubscribeGuidOfStrong<t: IInterface>(const aHandler: TmaxObjProcOf<t>;
      aMode: TmaxDelivery = TmaxDelivery.Posting): ImaxSubscription;
    procedure PostGuidOf<t: IInterface>(const aEvent: t);
    function TryPostGuidOf<t: IInterface>(const aEvent: t): boolean; overload;
    function PostResultGuidOf<t: IInterface>(const aEvent: t): TmaxPostResult; overload;
    function PostDelayedGuidOf<t: IInterface>(const aEvent: t; aDelayMs: Cardinal): ImaxDelayedPost;
    procedure PostManyGuidOf<t: IInterface>(const aEvents: array of t);
    procedure UnsubscribeAllFor(const aTarget: TObject);
    procedure Clear;
    procedure EnableSticky<t>(aEnable: boolean);
    procedure EnableStickyNamed(const aName: string; aEnable: boolean);
    procedure EnableCoalesceOf<t>(const aKeyOf: TmaxKeyFunc<t>; aWindowUs: integer = 0);
    procedure EnableCoalesceNamedOf<t>(const aName: string; const aKeyOf: TmaxKeyFunc<t>; aWindowUs: integer = 0);
    procedure EnableCoalesceGuidOf<t: IInterface>(const aKeyOf: TmaxKeyFunc<t>; aWindowUs: integer = 0);
    procedure SetPolicyFor<t>(const aPolicy: TmaxQueuePolicy);
    procedure SetPolicyNamed(const aName: string; const aPolicy: TmaxQueuePolicy);
    procedure SetPolicyGuidOf<t: IInterface>(const aPolicy: TmaxQueuePolicy);
    function GetPolicyFor<t>: TmaxQueuePolicy;
    function GetPolicyNamed(const aName: string): TmaxQueuePolicy;
    function GetPolicyGuidOf<t: IInterface>: TmaxQueuePolicy;
    function GetStatsFor<t>: TmaxTopicStats;
    function GetStatsNamed(const aName: string): TmaxTopicStats;
    function GetStatsGuidOf<t: IInterface>: TmaxTopicStats;
    function GetTotals: TmaxTopicStats;
  public
    function GetSelf: TObject;
    constructor Create(const aAsync: IEventNexusScheduler);
    procedure BeforeDestruction; override;
    destructor Destroy; override;
    procedure Dispatch(const aTopic: TmaxString; aDelivery: TmaxDelivery; const aHandler: TmaxProc; const aOnException: TmaxProc = nil); reintroduce;
  end;

  TNamedTopic = class(TmaxTopicBase)
  private
    fSubs: TArray<TNamedSubscriber>;
    fHasLast: boolean;
    fNextToken: TmaxSubscriptionToken;
    procedure PublishLocked(const aSubscriber: TNamedSubscriber);
    function PrepareSubscriber(const aHandler: TmaxProc; aMode: TmaxDelivery; const aMailbox: ImaxMailbox;
      const aMailboxInternal: ImaxBusMailbox; aTarget: TObject): TNamedSubscriber;
    procedure PruneDeadLocked;
  public
    function Add(const aHandler: TmaxProc; aMode: TmaxDelivery; out aState: ImaxSubscriptionState;
      const aMailbox: ImaxMailbox = nil; const aMailboxInternal: ImaxBusMailbox = nil): TmaxSubscriptionToken;
    procedure RemoveByToken(aToken: TmaxSubscriptionToken);
    function Snapshot: TArray<TNamedSubscriber>;
    procedure RemoveByTarget(const aTarget: TObject); override;
    procedure SetSticky(aEnable: boolean); override;
    procedure ResetTopic; override;
    function CacheAndSnapshot: TArray<TNamedSubscriber>;
    function HasCached: boolean;
  end;

  TMailboxNamedDispatchItem = class(TInterfacedObject, ImaxMailboxWorkItem, ImaxMailboxAdmission)
  private
    fGeneration: Int64;
    fHandler: TmaxProc;
    fOwner: TObject;
    fLifetime: ImaxBusLifetime;
    fState: ImaxSubscriptionState;
    fToken: TmaxSubscriptionToken;
    fTopic: TNamedTopic;
  public
    constructor Create(const aOwner: TObject; aGeneration: Int64; const aTopic: TNamedTopic;
      const aHandler: TmaxProc; aToken: TmaxSubscriptionToken; const aState: ImaxSubscriptionState);
    function CanEnqueue: Boolean;
    function ShouldPurge(const aOwner: TObject; aGeneration: Int64): Boolean;
    function Invoke: Boolean;
  end;

  TmaxSubscriptionBase = class(TInterfacedObject, ImaxSubscription)
  protected
    fDetached: Integer;
    fLifetime: ImaxBusLifetime;
    fState: ImaxSubscriptionState;
    procedure Detach; virtual; abstract;
  public
    constructor Create(const aState: ImaxSubscriptionState);
    destructor Destroy; override;
    procedure Unsubscribe;
    function WaitAndUnsubscribe(aTimeoutMs: Cardinal): Boolean;
    function IsActive: boolean;
  end;

  TmaxTypedSubscription<t> = class(TmaxSubscriptionBase)
  private
    fTopic: TTypedTopic<t>;
    fToken: TmaxSubscriptionToken;
  public
    constructor Create(aTopic: TTypedTopic<t>; aToken: TmaxSubscriptionToken; const aState: ImaxSubscriptionState);
    procedure Detach; override;
  end;

  TmaxNamedSubscription = class(TmaxSubscriptionBase)
  private
    fTopic: TNamedTopic;
    fToken: TmaxSubscriptionToken;
  public
    constructor Create(aTopic: TNamedTopic; aToken: TmaxSubscriptionToken; const aState: ImaxSubscriptionState);
    procedure Detach; override;
  end;

  TmaxNamedWildcardSubscription = class(TmaxSubscriptionBase)
  private
    fBus: TmaxBus;
    fToken: TmaxSubscriptionToken;
  public
    constructor Create(const aBus: TmaxBus; aToken: TmaxSubscriptionToken; const aState: ImaxSubscriptionState);
    procedure Detach; override;
  end;

  TmaxAutoBridgeSubscription = class(TmaxSubscriptionBase)
  private
    fBus: TmaxBus;
    fToken: TmaxSubscriptionToken;
  public
    constructor Create(const aBus: TmaxBus; aToken: TmaxSubscriptionToken; const aState: ImaxSubscriptionState);
    procedure Detach; override;
  end;

  TmaxDelayedPostHandle = class(TInterfacedObject, ImaxDelayedPost)
  private
    fBus: TmaxBus;
    fLifetime: ImaxBusLifetime;
    fEpoch: Int64;
    // 0 = pending, 1 = consumed (canceled, executed, or dropped)
    fState: integer;
    procedure SyncEpoch;
  public
    constructor Create(const aBus: TmaxBus; aEpoch: Int64);
    function Cancel: boolean;
    function IsPending: boolean;
  end;

function maxBusObj: TmaxBus; overload;
function maxBusObj(const aIntf: IInterface): TmaxBus; overload;

var
  gAsyncError: TOnAsyncError = nil;
  gDispatchTrace: TOnDispatchTrace = nil;
  gMainThreadPolicy: TmaxMainThreadPolicy = TmaxMainThreadPolicy.DegradeToPosting;

implementation

uses
  System.Character, System.Hash,
  {$IFDEF MSWINDOWS}
  Winapi.Windows,
  {$ENDIF}
  {$IFDEF LINUX}
  Posix.SysMman, Posix.Unistd,
  {$ENDIF}
  maxLogic.EventNexus.Threading.MaxAsync,
  maxLogic.EventNexus.Threading.RawThread, MaxLogic.StrUtils;

resourcestring
  SAggregateOccurred = '%d exception(s) occurred';
  SInvalidBusImplementation = 'Invalid bus implementation';

const
  cGuidNull: TGUID = '{00000000-0000-0000-0000-000000000000}';


var
  gTopicNames: IEqualityComparer<string>;
  gMetricSample: TOnMetricSample = nil;
  gMetricSampleIntervalTicks: UInt64 = 0;
  gBusLock: TmaxMonitorObject = nil;
  gAsyncLock: TmaxMonitorObject = nil;
  gBus: ImaxBus = nil;
  gAsyncScheduler: IEventNexusScheduler = nil;
  gAsyncFallback: IEventNexusScheduler = nil;



type
  TBusLifetime = class(TInterfacedObject, ImaxBusLifetime)
  private
    fOwner: TmaxBus;
    fManualUsers: Integer;
    [volatile] fEntries: Integer;
    [volatile] fPins: Integer;
  public
    constructor Create(aOwner: TmaxBus);
    function TryEnter(out aPin: ImaxBus): Boolean;
    procedure Leave(var aPin: ImaxBus);
    function Abandoned: Boolean;
    function Attached: Boolean;
    procedure Close;
  end;

  PDelphiWeakState = ^TDelphiWeakState;
  TDelphiWeakState = record
    [volatile] Generation: integer;
    [volatile] Alive: integer;
  end;

  TDelphiWeakRegistry = class
  private
    type
      TFreeInstanceThunk = procedure(aSelf: TObject);
    var
    fEntries: TDictionary<TObject, PDelphiWeakState>;
    fHooks: TDictionary<TClass, Pointer>;
    fLock: TCriticalSection;
    procedure RestoreHooks;
    function EnsureHook(const aObj: TObject): boolean;
    function PrepareFreeInstance(const aObj: TObject): Pointer;
  public
    constructor Create;
    destructor Destroy; override;
    function Observe(const aObj: TObject; out aStateRef: Pointer): UInt32;
    function IsAlive(const aObj: TObject; const aGeneration: UInt32; const aStateRef: Pointer): boolean;
    class function Instance: TDelphiWeakRegistry; static;
  end;

var
  gDelphiWeakRegistry: TDelphiWeakRegistry = nil;

procedure DelphiWeakFreeInstanceHook(aSelf: TObject); forward;

{ TDelphiWeakRegistry }

// Registry keys can outlive the receiver. Never call its virtual hash or equality methods.
function ReceiverIdentity: IEqualityComparer<TObject>;
begin
  Result := TEqualityComparer<TObject>.Construct(
    function(const aLeft, aRight: TObject): Boolean
    begin
      Result := Pointer(aLeft) = Pointer(aRight);
    end,
    function(const aValue: TObject): Integer
    begin
      Result := THashFNV1a32.GetHashValue(aValue, SizeOf(Pointer));
    end);
end;

constructor TDelphiWeakRegistry.Create;
var
  lClassComparer: IEqualityComparer<TClass>;
begin
  inherited Create;
  fEntries := TDictionary<TObject, PDelphiWeakState>.Create(ReceiverIdentity);

  lClassComparer := TEqualityComparer<TClass>.Construct(
    function(const aLeft, aRight: TClass): Boolean
    begin
      Result := Pointer(aLeft) = Pointer(aRight);
    end,
    function(const aValue: TClass): Integer
    begin
      Result := THashFNV1a32.GetHashValue(aValue, SizeOf(Pointer));
    end);
  fHooks := TDictionary<TClass, Pointer>.Create(lClassComparer);
  fLock := TCriticalSection.Create;
end;

destructor TDelphiWeakRegistry.Destroy;
var
  lPair: TPair<TObject, PDelphiWeakState>;
begin
  RestoreHooks;
  for lPair in fEntries do
    if lPair.Value <> nil then
      Dispose(lPair.Value);
  fLock.Free;
  fEntries.Free;
  fHooks.Free;
  inherited Destroy;
end;

class function TDelphiWeakRegistry.Instance: TDelphiWeakRegistry;
begin
  if gDelphiWeakRegistry = nil then
    gDelphiWeakRegistry := TDelphiWeakRegistry.Create;
  Result := gDelphiWeakRegistry;
end;

{$IFDEF MSWINDOWS}
function FreeInstanceOffset: Integer;
asm
  MOV EAX, VMTOFFSET TObject.FreeInstance
end;
{$ELSE}
function FreeInstanceOffset: Integer;
var
  lContext: TRttiContext;
  lMethod: TRttiMethod;
begin
  lContext := TRttiContext.Create;
  try
    lMethod := lContext.GetType(TObject).GetMethod('FreeInstance');
    if (lMethod = nil) or (lMethod.DispatchKind <> dkVtable) or (lMethod.VirtualIndex >= 0) then
      raise EmaxInvalidSubscription.Create('FreeInstance virtual slot unavailable');
    Result := lMethod.VirtualIndex * SizeOf(Pointer);
  finally
    lContext.Free;
  end;
end;
{$ENDIF}

{$IFDEF LINUX}
function LinuxSlotProtection(aSlot: PPointer): Integer;
var
  lReader: TStreamReader;
  lLine: string;
  lDash, lSpace: Integer;
  lFirst, lLimit: UInt64;
begin
  lReader := TStreamReader.Create('/proc/self/maps');
  try
    while not lReader.EndOfStream do
    begin
      lLine := lReader.ReadLine;
      lDash := Pos('-', lLine);
      lSpace := Pos(' ', lLine);
      if (lDash < 2) or (lSpace <= lDash) or (lSpace + 4 > Length(lLine)) then
        Continue;
      if not TryStrToUInt64('$' + Copy(lLine, 1, lDash - 1), lFirst) or
        not TryStrToUInt64('$' + Copy(lLine, lDash + 1, lSpace - lDash - 1), lLimit) then
        Continue;
      if (NativeUInt(aSlot) < lFirst) or (NativeUInt(aSlot) + SizeOf(Pointer) > lLimit) then
        Continue;
      if Copy(lLine, lSpace + 1, 4) = 'r--p' then
        Exit(PROT_READ);
      if Copy(lLine, lSpace + 1, 4) = 'rw-p' then
        Exit(PROT_READ or PROT_WRITE);
      Break;
    end;
  finally
    lReader.Free;
  end;
  raise EmaxInvalidSubscription.Create('Weak tracking requires a private non-executable VMT page');
end;
{$ENDIF}

procedure SetFreeInstanceSlot(aSlot: PPointer; aMethod: Pointer);
{$IF Defined(MSWINDOWS)}
var
  lOldProtect: Cardinal;
begin
  if not VirtualProtect(aSlot, SizeOf(Pointer), PAGE_EXECUTE_READWRITE, lOldProtect) then
    RaiseLastOSError;
  try
    aSlot^ := aMethod;
  finally
    if not VirtualProtect(aSlot, SizeOf(Pointer), lOldProtect, lOldProtect) then
      RaiseLastOSError;
  end;
end;
{$ELSEIF Defined(LINUX)}
var
  lPage: Pointer;
  lSize, lProtection: Integer;
begin
  lSize := sysconf(_SC_PAGESIZE);
  if lSize <= 0 then
    raise EmaxInvalidSubscription.Create('Cannot determine Linux page size');
  lPage := Pointer(NativeUInt(aSlot) - NativeUInt(aSlot) mod NativeUInt(lSize));
  lProtection := LinuxSlotProtection(aSlot);
  if (lProtection and PROT_WRITE) <> 0 then
  begin
    aSlot^ := aMethod;
    Exit;
  end;
  if mprotect(lPage, lSize, lProtection or PROT_WRITE) <> 0 then
    RaiseLastOSError;
  try
    aSlot^ := aMethod;
  finally
    if mprotect(lPage, lSize, lProtection) <> 0 then
      RaiseLastOSError;
  end;
end;
{$ELSE}
begin
  raise EmaxInvalidSubscription.Create('Weak tracking unavailable on this platform');
end;
{$ENDIF}

// Receivers in units initialized before Core can outlive our registry.
procedure TDelphiWeakRegistry.RestoreHooks;
var
  lHook: TPair<TClass, Pointer>;
  lSlot: PPointer;
begin
  for lHook in fHooks do
  begin
    lSlot := PPointer(NativeInt(lHook.Key) + FreeInstanceOffset);
    if lSlot^ = @DelphiWeakFreeInstanceHook then
      SetFreeInstanceSlot(lSlot, lHook.Value);
  end;
end;

function TDelphiWeakRegistry.EnsureHook(const aObj: TObject): Boolean;
var
  lClass: TClass;
  lSlot: PPointer;
begin
  if aObj = nil then
    Exit(False);
  lClass := aObj.ClassType;
  fLock.Enter;
  try
    if fHooks.ContainsKey(lClass) then
      Exit(True);
    lSlot := PPointer(NativeInt(lClass) + FreeInstanceOffset);
    if (lSlot^ = nil) or (lSlot^ = @DelphiWeakFreeInstanceHook) then
      Exit(False);
    fHooks.Add(lClass, lSlot^);
    try
      SetFreeInstanceSlot(lSlot, @DelphiWeakFreeInstanceHook);
    except
      // A failed permission restore can leave the hook installed.
      if lSlot^ <> @DelphiWeakFreeInstanceHook then
        fHooks.Remove(lClass);
      raise;
    end;
    Result := True;
  finally
    fLock.Leave;
  end;
end;

function TDelphiWeakRegistry.PrepareFreeInstance(const aObj: TObject): Pointer;
var
  lState: PDelphiWeakState;
  lClass: TClass;
begin
  Result := nil;
  if aObj = nil then
    exit;
  fLock.Enter;
  try
    lClass := aObj.ClassType;
    if not fHooks.TryGetValue(lClass, Result) then
      Result := nil;
    if fEntries.TryGetValue(aObj, lState) then
    begin
      lState^.Alive := 0;
      if lState^.Generation = High(integer) then
        lState^.Generation := 1
      else
        Inc(lState^.Generation);
    end;
  finally
    fLock.Leave;
  end;
end;

function TDelphiWeakRegistry.Observe(const aObj: TObject; out aStateRef: Pointer): UInt32;
var
  lState: PDelphiWeakState;
begin
  aStateRef := nil;
  if aObj = nil then
    exit(0);
  if not EnsureHook(aObj) then
    raise EmaxInvalidSubscription.Create('Cannot track weak receiver lifetime');
  fLock.Enter;
  try
    if fEntries.TryGetValue(aObj, lState) then
    begin
      lState^.Alive := 1;
      aStateRef := lState;
      exit(UInt32(lState^.Generation));
    end;
    New(lState);
    lState^.Generation := 1;
    lState^.Alive := 1;
    fEntries.Add(aObj, lState);
    aStateRef := lState;
    Result := UInt32(lState^.Generation);
  finally
    fLock.Leave;
  end;
end;

function TDelphiWeakRegistry.IsAlive(const aObj: TObject; const aGeneration: UInt32;
  const aStateRef: Pointer): boolean;
var
  lState: PDelphiWeakState;
  lGeneration: UInt32;
begin
  if (aObj = nil) or (aGeneration = 0) then
    exit(True);
  if aStateRef <> nil then
  begin
    lState := PDelphiWeakState(aStateRef);
    if TInterlocked.CompareExchange(lState^.Alive, 0, 0) = 0 then
      exit(False);
    lGeneration := UInt32(TInterlocked.CompareExchange(lState^.Generation, 0, 0));
    exit(lGeneration = aGeneration);
  end;

  fLock.Enter;
  try
    if fEntries.TryGetValue(aObj, lState) then
      Result := (lState^.Alive <> 0) and (UInt32(lState^.Generation) = aGeneration)
    else
      Result := False;
  finally
    fLock.Leave;
  end;
end;

procedure DelphiWeakFreeInstanceHook(aSelf: TObject);
var
  lOrig: Pointer;
begin
  lOrig := TDelphiWeakRegistry.Instance.PrepareFreeInstance(aSelf);
  if lOrig <> nil then
    TDelphiWeakRegistry.TFreeInstanceThunk(lOrig)(aSelf);
end;

{ maxSubscribeAttribute }

constructor maxSubscribeAttribute.Create(aDelivery: TmaxDelivery);
begin
  Name := '';
  Delivery := aDelivery;
end;

constructor maxSubscribeAttribute.Create(const aName: string; aDelivery: TmaxDelivery);
begin
  Name := aName;
  Delivery := aDelivery;
end;

procedure AutoSubscribe(const aInstance: TObject);
var
  lBus: ImaxBus;
  lBusImpl: ImaxBusImpl;
begin
  if aInstance = nil then
    Exit;
  lBus := maxBus;
  if not Supports(lBus, ImaxBusImpl, lBusImpl) then
    raise Exception.Create(SInvalidBusImplementation);
  TmaxBus(lBusImpl.GetSelf).AutoSubscribeInstance(aInstance);
end;

procedure AutoUnsubscribe(const aInstance: TObject);
var
  lBusImpl: ImaxBusImpl;
begin
  if (aInstance = nil) or (gBus = nil) then
    Exit;
  if not Supports(gBus, ImaxBusImpl, lBusImpl) then
    raise Exception.Create(SInvalidBusImplementation);
  TmaxBus(lBusImpl.GetSelf).AutoUnsubscribeInstance(aInstance);
end;

var
  gObserverFailures: Int64;
  gHookLock: TLightweightMREW;

threadvar
  gReportingError: Boolean;
  gSampling: Boolean;
  gTracing: Boolean;

function maxObserverFailureCount: Int64;
begin
  Result := TInterlocked.Read(gObserverFailures);
end;

class procedure TmaxTopicBase.ReportAsyncError(const aTopic: string; const aError: Exception);
var
  lHandler: TOnAsyncError;
begin
  if gReportingError then
    Exit;
  gHookLock.BeginRead;
  try
    lHandler := gAsyncError;
  finally
    gHookLock.EndRead;
  end;
  if not Assigned(lHandler) then
    Exit;
  gReportingError := True;
  try
    try
      lHandler(aTopic, aError);
    except
      on e: Exception do
        TInterlocked.Increment(gObserverFailures);
    end;
  finally
    gReportingError := False;
  end;
end;

class procedure TmaxTopicBase.NotifyTrace(const aTrace: TmaxDispatchTrace);
var
  lHandler: TOnDispatchTrace;
begin
  if gTracing then
    Exit;
  gHookLock.BeginRead;
  try
    lHandler := gDispatchTrace;
  finally
    gHookLock.EndRead;
  end;
  if not Assigned(lHandler) then
    Exit;
  gTracing := True;
  try
    try
      lHandler(aTrace);
    except
      on e: Exception do
      begin
        TInterlocked.Increment(gObserverFailures);
        TmaxTopicBase.ReportAsyncError(aTrace.Topic, e);
      end;
    end;
  finally
    gTracing := False;
  end;
end;

{ EmaxDispatchError }

constructor EmaxDispatchError.Create(const aInner: TmaxExceptionList);
begin
  Create(aInner, nil);
end;

constructor EmaxDispatchError.Create(const aInner: TmaxExceptionList; const aDetails: TArray<TmaxDispatchErrorDetail>);
begin
  fInner := aInner;
  fDetails := Copy(aDetails);
  inherited CreateFmt(SAggregateOccurred, [fInner.Count]);
end;

destructor EmaxDispatchError.Destroy;
begin
  fInner.Free;
  inherited Destroy;
end;

class function TmaxBus.DispatchErrorDetail(const aTopic: TmaxString; aMode: TmaxDelivery; aToken: TmaxSubscriptionToken;
  aSubscriberKind: TmaxDispatchSubscriberKind; aSubscriberIndex: Integer; const aException: Exception): TmaxDispatchErrorDetail;
begin
  Result.ExceptionClassName := aException.ClassName;
  Result.ExceptionMessage := aException.Message;
  Result.Topic := aTopic;
  Result.Delivery := aMode;
  Result.SubscriberToken := aToken;
  Result.SubscriberKind := aSubscriberKind;
  Result.SubscriberIndex := aSubscriberIndex;
end;

class procedure TmaxBus.AddDispatchError(const aDetail: TmaxDispatchErrorDetail; var aErrors: TmaxExceptionList;
  var aDetails: TArray<TmaxDispatchErrorDetail>);
var
  lCount: Integer;
begin
  if aErrors = nil then
    aErrors := TmaxExceptionList.Create(True);
  aErrors.Add(Exception.Create(aDetail.ExceptionMessage));
  lCount := Length(aDetails);
  SetLength(aDetails, lCount + 1);
  aDetails[lCount] := aDetail;
end;

class procedure TmaxBus.RaiseBulkFailure(aError: Exception; aErrors: TmaxExceptionList;
  var aDetails: TArray<TmaxDispatchErrorDetail>);
var
  lDetail: TmaxDispatchErrorDetail;
begin
  if (aError is EmaxMainThreadRequired) and (EmaxMainThreadRequired(aError).fDetail.SubscriberToken <> 0) then
    lDetail := EmaxMainThreadRequired(aError).fDetail
  else
  begin
    // The failed operation may precede receiver selection, for example in a key selector.
    lDetail := DispatchErrorDetail('', Posting, 0, TmaxDispatchSubscriberKind.Unknown, -1, aError);
    if Length(aDetails) > 0 then
      lDetail.Topic := aDetails[0].Topic;
  end;
  AddDispatchError(lDetail, aErrors, aDetails);
  raise EmaxDispatchError.Create(aErrors, aDetails);
end;

class procedure TmaxBus.MergeDispatchError(aSource, aTarget: EmaxDispatchError);
begin
  MergeDispatchError(aSource, aTarget.fInner, aTarget.fDetails);
  aTarget.Message := Format(SAggregateOccurred, [aTarget.fInner.Count]);
end;

class procedure TmaxBus.AddDispatchError(const aDetail: TmaxDispatchErrorDetail; var aFailure: EmaxDispatchError);
begin
  if aFailure = nil then
    aFailure := EmaxDispatchError.Create(TmaxExceptionList.Create(True));
  AddDispatchError(aDetail, aFailure.fInner, aFailure.fDetails);
  aFailure.Message := Format(SAggregateOccurred, [aFailure.fInner.Count]);
end;

procedure TmaxBus.TInvokeTrace.Start(const aTopic: string; aMode: TmaxDelivery; aToken: UInt64; aIndex: Integer);
begin
  Started := 0;
  if not Assigned(gDispatchTrace) or gTracing then
    Exit;
  Event := Default(TmaxDispatchTrace);
  Event.Kind := TraceInvokeStart;
  Event.Topic := aTopic;
  Event.Delivery := aMode;
  Event.SubscriberToken := aToken;
  Event.SubscriberIndex := aIndex;
  TmaxTopicBase.NotifyTrace(Event);
  Started := TMaxStopwatch.GetTimeStamp;
end;

procedure TmaxBus.TInvokeTrace.Finish(aError: Exception);
begin
  if Started = 0 then
    Exit;
  if TMaxStopwatch.Frequency > 0 then
    Event.DurationUs := ((TMaxStopwatch.GetTimeStamp - Started) * 1000000) div TMaxStopwatch.Frequency;
  Started := 0;
  if aError = nil then
    Event.Kind := TraceInvokeEnd
  else
  begin
    Event.Kind := TraceInvokeError;
    Event.ExceptionClassName := aError.ClassName;
    Event.ExceptionMessage := aError.Message;
  end;
  TmaxTopicBase.NotifyTrace(Event);
end;

class function TmaxBus.WildcardPrefixMatches(const aPrefix: TmaxString; const aName: TmaxString): boolean;
begin
  if aPrefix = '' then
    Exit(True);
  if Length(aName) < Length(aPrefix) then
    Exit(False);
  // Only ASCII pairs can use the cheap rejection before copying the prefix.
  if (Ord(aName[1]) < 128) and (Ord(aPrefix[1]) < 128) and
    ((Ord(aName[1]) or $20) <> (Ord(aPrefix[1]) or $20)) then
    Exit(False);
  Result := gTopicNames.Equals(Copy(aName, 1, Length(aPrefix)), aPrefix);
end;

class function TmaxBus.TryParseWildcardPattern(const aPattern: TmaxString; out aPrefix: TmaxString): boolean;
var
  lLen: integer;
  lBody: TmaxString;
begin
  aPrefix := '';
  lLen := Length(aPattern);
  if lLen = 0 then
    Exit(False);
  if aPattern = '*' then
    Exit(True);
  if aPattern[lLen] <> '*' then
    Exit(False);
  lBody := Copy(aPattern, 1, lLen - 1);
  if Pos('*', lBody) <> 0 then
    Exit(False);
  aPrefix := lBody;
  Result := True;
end;

function TmaxBus.AddNamedWildcard(const aPattern: TmaxString; const aPrefix: TmaxString; const aHandler: TmaxProc;
  aMode: TmaxDelivery; out aState: ImaxSubscriptionState): TmaxSubscriptionToken;
var
  i: Integer;
  lNew: TArray<TNamedWildcardSubscriber>;
  lSub: TNamedWildcardSubscriber;
  lStateObj: TmaxSubscriptionState;
begin
  TMonitor.Enter(fNamedWildcardLock);
  try
    if fNamedWildcardNextToken = 0 then
      fNamedWildcardNextToken := 1;
    lSub.Pattern := aPattern;
    lSub.Prefix := aPrefix;
    lSub.PrefixLen := Length(aPrefix);
    lSub.Handler := aHandler;
    lSub.Mode := aMode;
    lSub.Token := fNamedWildcardNextToken;
    lStateObj := TmaxSubscriptionState.Create;
    lSub.State := lStateObj;
    lSub.StateObj := lStateObj;
    aState := lStateObj;
    Inc(fNamedWildcardNextToken);

    // Publish one ordered list. Equal-length prefixes keep their registration order.
    lNew := Copy(fNamedWildcardSubs);
    i := Length(lNew);
    while (i > 0) and (lNew[i - 1].PrefixLen < lSub.PrefixLen) do
      Dec(i);
    Insert(lSub, lNew, i);
    fNamedWildcardSubs := lNew;
    Result := lSub.Token;
  finally
    TMonitor.Exit(fNamedWildcardLock);
  end;
end;

procedure TmaxBus.RemoveNamedWildcardByToken(aToken: TmaxSubscriptionToken);
var
  i: Integer;
  lNew, lPrevious: TArray<TNamedWildcardSubscriber>;
begin
  TMonitor.Enter(fNamedWildcardLock);
  try
    for i := 0 to High(fNamedWildcardSubs) do
      if fNamedWildcardSubs[i].Token = aToken then
      begin
        lPrevious := fNamedWildcardSubs;
        lPrevious[i].State.Deactivate;
        lNew := Copy(lPrevious);
        Delete(lNew, i, 1);
        fNamedWildcardSubs := lNew;
        Break;
      end;
  finally
    TMonitor.Exit(fNamedWildcardLock);
    lPrevious := nil;
  end;
end;

function TmaxBus.SnapshotNamedWildcardMatches(const aName: TmaxString): TArray<TNamedWildcardSubscriber>;
var
  i, lMatches: Integer;
  lSnapshot: TArray<TNamedWildcardSubscriber>;
begin
  Result := nil;
  TMonitor.Enter(fNamedWildcardLock);
  try
    lSnapshot := fNamedWildcardSubs;
  finally
    TMonitor.Exit(fNamedWildcardLock);
  end;
  lMatches := 0;
  for i := 0 to High(lSnapshot) do
    if WildcardPrefixMatches(lSnapshot[i].Prefix, aName) and lSnapshot[i].State.IsActive then
    begin
      if lMatches = 0 then
        SetLength(Result, Length(lSnapshot) - i);
      Result[lMatches] := lSnapshot[i];
      Inc(lMatches);
    end;
  if lMatches > 0 then
    SetLength(Result, lMatches);
end;

class procedure TmaxBus.MergeDispatchError(const aSource: EmaxDispatchError; var aErrors: TmaxExceptionList;
  var aDetails: TArray<TmaxDispatchErrorDetail>);
var
  lIdx: integer;
  lBase: integer;
  lDetailCount: integer;
begin
  if aSource = nil then
    Exit;

  if (aSource.Inner <> nil) and (aSource.Inner.Count > 0) then
  begin
    if aErrors = nil then
      aErrors := TmaxExceptionList.Create(True);
    for lIdx := 0 to aSource.Inner.Count - 1 do
      aErrors.Add(Exception.Create(aSource.Inner[lIdx].Message));
  end;

  lDetailCount := Length(aSource.Details);
  if lDetailCount = 0 then
    Exit;
  lBase := Length(aDetails);
  SetLength(aDetails, lBase + lDetailCount);
  for lIdx := 0 to lDetailCount - 1 do
    aDetails[lBase + lIdx] := aSource.Details[lIdx];
end;

class function TmaxBus.HotTopicSlot(aKey: PTypeInfo): Integer;
begin
  Result := Integer((NativeUInt(aKey) shr 3) xor (NativeUInt(aKey) shr 9)) and cHotTopicMask;
end;

function TmaxBus.GuidForType(const aTypeKey: PTypeInfo): TGuid;
begin
  if (aTypeKey = nil) or (aTypeKey.Kind <> tkInterface) then
    Exit(cGuidNull);
  Result := GetTypeData(aTypeKey)^.Guid;
end;

{ TmaxAutoBridgeEntry }

constructor TmaxAutoBridgeEntry.Create(aFamily: TmaxTopicFamily; aToken: TmaxSubscriptionToken;
  const aParamType: PTypeInfo; const aNameKey: TmaxString; const aGuidKey: TGuid; const aMethodPtr: TMethod;
  aMode: TmaxDelivery; const aState: ImaxSubscriptionState; const aStateObj: TmaxSubscriptionState;
  const aTarget: TObject);
begin
  inherited Create;
  Family := aFamily;
  Token := aToken;
  ParamType := aParamType;
  NameKey := aNameKey;
  GuidKey := aGuidKey;
  MethodPtr := aMethodPtr;
  Mode := aMode;
  State := aState;
  StateObj := aStateObj;
  Target := TmaxWeakTarget.Create(aTarget);
  Target.ReportFaults := True;
end;

{ TmaxWeakTarget }

class function TmaxWeakTarget.Create(const aObj: TObject): TmaxWeakTarget;
begin
  Result.Raw := aObj;
  Result.ReportFaults := False;
  Result.StateRef := nil;
  if aObj <> nil then
    Result.Generation := TDelphiWeakRegistry.Instance.Observe(aObj, Result.StateRef)
  else
    Result.Generation := 0;
end;

class function TmaxWeakTarget.CreateStrong(const aObj: TObject): TmaxWeakTarget;
begin
  Result.Raw := aObj;
  Result.ReportFaults := False;
  Result.Generation := 0;
  Result.StateRef := nil;
end;

function TmaxWeakTarget.Matches(const aObj: TObject): boolean;
begin
  Result := (Raw <> nil) and (Raw = aObj);
end;

function TmaxWeakTarget.AutoRemoveOnFault: boolean;
begin
  Result := (Raw <> nil) and (Generation <> 0) and not ReportFaults;
end;

function TmaxWeakTarget.IsAlive: boolean;
begin
  if (Raw = nil) or (Generation = 0) then
    exit(True);
  // Registry records are never freed or moved, so an aligned read is enough here.
  if StateRef <> nil then
    Exit((PDelphiWeakState(StateRef)^.Alive <> 0) and (UInt32(PDelphiWeakState(StateRef)^.Generation) = Generation));
  Result := TDelphiWeakRegistry.Instance.IsAlive(Raw, Generation, StateRef);
end;

threadvar
  gInvocation: PmaxInvocation;

type
  TmaxAutoGroup = class(TInterfacedObject, ImaxSubscription)
  private
    fBus: TmaxBus;
    fLifetime: ImaxBusLifetime;
    fTarget: TObject;
    fMembers: TmaxSubList;
    function OnCurrentStack: Boolean;
  public
    constructor Create(aBus: TmaxBus; aTarget: TObject);
    destructor Destroy; override;
    procedure Unsubscribe;
    function WaitAndUnsubscribe(aTimeoutMs: Cardinal): Boolean;
    function IsActive: Boolean;
  end;

function AutoSubscribeWaitable(const aInstance: TObject): ImaxSubscription;
begin
  if aInstance = nil then
    Exit(nil);
  Result := TmaxAutoGroup.Create(maxBusObj, aInstance);
end;

constructor TmaxAutoGroup.Create(aBus: TmaxBus; aTarget: TObject);
begin
  inherited Create;
  fLifetime := aBus.fLifetime;
  fBus := aBus;
  fTarget := aTarget;
  fMembers := TmaxSubList.Create;
  aBus.AutoSubscribeInstance(aTarget, fMembers);
end;

destructor TmaxAutoGroup.Destroy;
begin
  if fMembers <> nil then
    Unsubscribe;
  fMembers.Free;
  inherited;
end;

procedure TmaxAutoGroup.Unsubscribe;
var
  lMember: ImaxSubscription;
  lPin: ImaxBus;
  lRegistered: TmaxSubList;
begin
  for lMember in fMembers do
    lMember.Unsubscribe;
  if (fMembers.Count = 0) or not fLifetime.TryEnter(lPin) then
    Exit;
  try
    TMonitor.Enter(fBus.fAutoSubsLock);
    try
      // A retry can outlive a rebind or even the receiver's address.
      if fBus.fAutoSubs.TryGetValue(fTarget, lRegistered) and
        (lRegistered.Count = fMembers.Count) and (lRegistered[0] = fMembers[0]) then
        fBus.fAutoSubs.Remove(fTarget);
    finally
      TMonitor.Exit(fBus.fAutoSubsLock);
    end;
  finally
    fLifetime.Leave(lPin);
  end;
end;

function TmaxAutoGroup.IsActive: Boolean;
var
  lMember: ImaxSubscription;
begin
  for lMember in fMembers do
    if lMember.IsActive then
      Exit(True);
  Result := False;
end;

function TmaxAutoGroup.OnCurrentStack: Boolean;
var
  lFrame: PmaxInvocation;
  lMember: ImaxSubscription;
begin
  lFrame := gInvocation;
  while lFrame <> nil do
  begin
    for lMember in fMembers do
      if lFrame.State = ((lMember as TmaxSubscriptionBase).fState as TObject) then
        Exit(True);
    lFrame := lFrame.Previous;
  end;
  Result := False;
end;

function TmaxAutoGroup.WaitAndUnsubscribe(aTimeoutMs: Cardinal): Boolean;
var
  lMember: ImaxSubscription;
  lRemaining: Int64;
  lWatch: TStopwatch;
begin
  lWatch := TStopwatch.StartNew;
  Unsubscribe;
  // Detect self-wait before blocking on a sibling that may need this handler.
  if OnCurrentStack then
    Exit(False);
  for lMember in fMembers do
  begin
    lRemaining := Int64(aTimeoutMs) - lWatch.ElapsedMilliseconds;
    if lRemaining < 0 then
      lRemaining := 0;
    if not lMember.WaitAndUnsubscribe(Cardinal(lRemaining)) then
      Exit(False);
  end;
  Result := True;
end;

{ TmaxSubscriptionState }

constructor TmaxSubscriptionState.Create;
begin
  inherited Create;
  fActive := 1;
  fInFlight := 0;
end;

class function TmaxSubscriptionState.InvocationStack: PPmaxInvocation;
begin
  Result := @gInvocation;
end;

function TmaxSubscriptionState.TryAdmit: Boolean;
begin
  if fActive = 0 then
    Exit(False);
  // The increment is a full fence. Either we see the deactivation or its waiter sees us.
  AtomicIncrement(fInFlight);
  Result := fActive <> 0;
  if not Result then
    Retire;
end;

procedure TmaxSubscriptionState.Retire;
begin
  if (AtomicDecrement(fInFlight) = 0) and (fActive = 0) then
    SignalIdle;
end;

procedure TmaxSubscriptionState.SignalIdle;
begin
  TMonitor.Enter(Self);
  try
    TMonitor.PulseAll(Self);
  finally
    TMonitor.Exit(Self);
  end;
end;

function TmaxSubscriptionState.TryEnter(out aFrame: TmaxInvocation): Boolean;
begin
  if not TryAdmit then
    Exit(False);
  aFrame.State := Self;
  aFrame.fPostingTopic := nil;
  aFrame.Previous := gInvocation;
  gInvocation := @aFrame;
  Result := True;
end;

procedure TmaxSubscriptionState.Leave;
begin
  gInvocation := gInvocation.Previous;
  Retire;
end;

function TmaxSubscriptionState.WaitForIdle(aTimeoutMs: Cardinal): Boolean;
var
  lFrame: PmaxInvocation;
  lWatch: TStopwatch;
  lRemaining: Int64;
begin
  if TInterlocked.CompareExchange(fInFlight, 0, 0) = 0 then
    Exit(True);
  if aTimeoutMs = 0 then
    Exit(False);
  // A nested post can be waiting on an outer handler on the same thread.
  lFrame := gInvocation;
  while lFrame <> nil do
  begin
    if lFrame.State = Self then
      Exit(False);
    lFrame := lFrame.Previous;
  end;
  lWatch := TStopwatch.StartNew;
  TMonitor.Enter(Self);
  try
    while TInterlocked.CompareExchange(fInFlight, 0, 0) <> 0 do
    begin
      lRemaining := Int64(aTimeoutMs) - lWatch.ElapsedMilliseconds;
      if lRemaining <= 0 then
        Exit(False);
      if lRemaining > High(Integer) then
        lRemaining := High(Integer);
      TMonitor.Wait(Self, Cardinal(lRemaining));
    end;
    Result := True;
  finally
    TMonitor.Exit(Self);
  end;
end;

procedure TmaxSubscriptionState.Deactivate;
begin
  TInterlocked.Exchange(fActive, 0);
end;

function TmaxSubscriptionState.IsActive: boolean;
begin
  Result := TInterlocked.CompareExchange(fActive, 0, 0) <> 0;
end;

{ TmaxTopicBase }

// For monitors that many threads hold for a moment. TMonitor.Enter soon calls Sleep(1), which can take 16 ms on Windows.
class procedure TmaxTopicBase.EnterBusy(aMonitor: TObject);
const
  cAttempts = 2000;
  cAttemptsPerYield = 16;
var
  i: Integer;
begin
  for i := 1 to cAttempts do
  begin
    if TMonitor.TryEnter(aMonitor) then
      Exit;
    if i mod cAttemptsPerYield = 0 then
      TThread.Yield
    else
      TThread.SpinWait(10);
  end;
  TMonitor.Enter(aMonitor);
end;

constructor TmaxTopicBase.Create;
begin
  inherited Create;
  fQueue := TmaxProcQueue.Create;
  fSticky := False;
  fPolicy.MaxDepth := 0;
  fPolicy.Overflow := DropNewest;
  fPolicy.DeadlineUs := 0;
  fPolicyExplicit := False;
  fMetricName := '';
	fLastMetricSample := 0;
	fWarnedHighWater := False;
	fPostsTotal.Value := 0;
	fDeliveredTotal.Value := 0;
	fDroppedTotal.Value := 0;
	fExceptionsTotal.Value := 0;
	fMaxQueueDepth := 0;
	fCurrentQueueDepth := 0;
end;

destructor TmaxTopicBase.Destroy;
begin
  fQueue.Free;
  inherited Destroy;
end;

function TmaxTopicBase.TryClaim(out aOwner: Integer): Boolean;
var
  lState: Integer;
begin
  lState := fState;
  if (lState and cStateFlags) <> 0 then
    Exit(False);
  aOwner := lState or cStateBusy;
  Result := AtomicCmpExchange(fState, aOwner, lState) = lState;
end;

procedure TmaxTopicBase.ReleaseClaim(aOwner: Integer);
begin
  if AtomicCmpExchange(fState, aOwner and not cStateFlags, aOwner) <> aOwner then
    DrainQueue(aOwner);
end;

// Posting can claim or release at any time, even while we hold the monitor.
function TmaxTopicBase.ClaimOrFlagLocked(out aOwner: Integer): Boolean;
begin
  repeat
    if FlagOwnerLocked then
      Exit(False);
  until TryClaim(aOwner);
  fQueueOwner := TThread.CurrentThread.ThreadID;
  Result := True;
end;

function TmaxTopicBase.FlagOwnerLocked: Boolean;
var
  lState: Integer;
begin
  repeat
    // Order this read after the caller's preceding queue or subscriber update.
    lState := AtomicCmpExchange(fState, 0, 0);
    if (lState and cStateBusy) = 0 then
      Exit(False);
  until AtomicCmpExchange(fState, lState or cStateAttention, lState) = lState;
  Result := True;
end;

procedure TmaxTopicBase.RetireLocked(const aStorage: IInterface);
begin
  if FlagOwnerLocked or (fOrphans <> 0) then
    fRetired := fRetired + [aStorage];
end;

procedure TmaxTopicBase.SetMetricName(const aName: TmaxString);
begin
  if (fMetricName = '') and (aName <> '') then
    fMetricName := aName;
end;

function TmaxTopicBase.MetricName: TmaxString;
begin
  Result := fMetricName;
end;

procedure TmaxTopicBase.SetPolicy(const aPolicy: TmaxQueuePolicy);
begin
  TMonitor.Enter(Self);
  try
    fPolicy := aPolicy;
    fPolicyExplicit := True;
    fWarnedHighWater := False;
    TMonitor.PulseAll(Self);
  finally
    TMonitor.Exit(Self);
  end;
end;

procedure TmaxTopicBase.SetPolicyImplicit(const aPolicy: TmaxQueuePolicy);
begin
  TMonitor.Enter(Self);
  try
    if fPolicyExplicit then
      Exit;
    fPolicy := aPolicy;
    fPolicyExplicit := False;
    fWarnedHighWater := False;
    TMonitor.PulseAll(Self);
  finally
    TMonitor.Exit(Self);
  end;
end;

function TmaxTopicBase.GetPolicy: TmaxQueuePolicy;
begin
  TMonitor.Enter(Self);
  try
    Result := fPolicy;
  finally
    TMonitor.Exit(Self);
  end;
end;

function TmaxTopicBase.HasExplicitPolicy: boolean;
begin
  Result := fPolicyExplicit;
end;

procedure TmaxTopicBase.TouchMetrics;
var
  lNow, lInterval: UInt64;
  lHandler: TOnMetricSample;
  lName: string;
  lStats: TmaxTopicStats;
begin
  if not Assigned(gMetricSample) or gSampling then
    Exit;
  gHookLock.BeginRead;
  try
    lHandler := gMetricSample;
    lInterval := gMetricSampleIntervalTicks;
  finally
    gHookLock.EndRead;
  end;
  if not Assigned(lHandler) then
    Exit;
  TMonitor.Enter(Self);
  try
    lName := fMetricName;
    if lName = '' then
      Exit;
    if lInterval <> 0 then
    begin
      lNow := UInt64(TMaxStopwatch.GetTimeStamp);
      if (fLastMetricSample <> 0) and ((lNow - fLastMetricSample) < lInterval) then
        Exit;
      fLastMetricSample := lNow;
    end;
    lStats := GetStats;
  finally
    TMonitor.Exit(Self);
  end;
  gSampling := True;
  try
    try
      lHandler(lName, lStats);
    except
      on e: Exception do
      begin
        TInterlocked.Increment(gObserverFailures);
        TmaxTopicBase.ReportAsyncError(lName, e);
      end;
    end;
  finally
    gSampling := False;
  end;
end;

procedure TmaxTopicBase.CheckHighWater;
begin
	if fPolicy.MaxDepth = 0 then
	begin
		if (not fWarnedHighWater) and (fCurrentQueueDepth > 10000) then
		begin
			fWarnedHighWater := True;
			fLastMetricSample := 0;
		end
		else if fWarnedHighWater and (fCurrentQueueDepth <= 5000) then
		begin
			fWarnedHighWater := False;
			fLastMetricSample := 0;
		end;
	end;
end;

procedure TmaxTopicBase.AddPost;
begin
	TInterlocked.Add(fPostsTotal.Value, 1);
	TouchMetrics;
end;

function TmaxTopicBase.Epoch: Integer;
begin
	Result := fState and not cStateFlags;
end;

// Pass the epoch from before the handler ran. ResetTopic changes it, so a cleared handler counts for nothing.
// A Clear on another thread can still slip in between the check and the update. We accept that for a statistic.
procedure TmaxTopicBase.AddDelivered(aEpoch, aCount: Integer);
begin
	if (aCount > 0) and (aEpoch = Epoch) then
		TInterlocked.Add(fDeliveredTotal.Value, Int64(aCount));
	TouchMetrics;
end;

procedure TmaxTopicBase.AddDropped;
begin
	TInterlocked.Add(fDroppedTotal.Value, 1);
	TouchMetrics;
end;

procedure TmaxTopicBase.AddException(aEpoch: Integer);
begin
	if aEpoch = Epoch then
		TInterlocked.Add(fExceptionsTotal.Value, 1);
	TouchMetrics;
end;

function TmaxTopicBase.GetStats: TmaxTopicStats;
begin
	Result.PostsTotal := UInt64(TInterlocked.Read(fPostsTotal.Value));
	Result.DeliveredTotal := UInt64(TInterlocked.Read(fDeliveredTotal.Value));
	Result.DroppedTotal := UInt64(TInterlocked.Read(fDroppedTotal.Value));
	Result.ExceptionsTotal := UInt64(TInterlocked.Read(fExceptionsTotal.Value));
	Result.MaxQueueDepth := fMaxQueueDepth;
	Result.CurrentQueueDepth := fCurrentQueueDepth;
end;

function TmaxTopicBase.IsProcessing: boolean;
begin
  TMonitor.Enter(Self);
  try
    Result := (fState and cStateBusy) <> 0;
  finally
    TMonitor.Exit(Self);
  end;
end;

procedure TmaxTopicBase.ResetLocked(out aDiscarded: TmaxProcQueue);
begin
  fQueueOwner := 0;
  // The interrupted owner finds a new epoch and leaves the queue alone.
  if (AtomicExchange(fState, (fState and not cStateFlags) + cStateEpoch) and cStateBusy) <> 0 then
    Inc(fOrphans);
  aDiscarded := nil;
  if fQueue.Count <> 0 then
  begin
    aDiscarded := fQueue;
    fQueue := TmaxProcQueue.Create;
  end;
  fLastMetricSample := 0;
  fWarnedHighWater := False;
  TInterlocked.Exchange(fPostsTotal.Value, 0);
  TInterlocked.Exchange(fDeliveredTotal.Value, 0);
  TInterlocked.Exchange(fDroppedTotal.Value, 0);
  TInterlocked.Exchange(fExceptionsTotal.Value, 0);
  fMaxQueueDepth := 0;
  fCurrentQueueDepth := 0;
  TMonitor.PulseAll(Self);
end;

procedure TmaxTopicBase.ResetTopic;
var
  lDiscarded: TmaxProcQueue;
begin
  TMonitor.Enter(Self);
  try
    ResetLocked(lDiscarded);
  finally
    TMonitor.Exit(Self);
  end;
  lDiscarded.Free;
end;

function TmaxTopicBase.Enqueue(const aProc: TmaxProc): boolean;
var
  lDispatchedInline: boolean;
begin
  Result := EnqueueWithDispatchFlag(aProc, lDispatchedInline);
end;

// False ends the caller's ownership. It then releases the retired subscribers outside the monitor.
function TmaxTopicBase.TakeQueued(aOwner: Integer; out aProc: TmaxProc; out aRetired: TArray<IInterface>): Boolean;
var
  lCurrent: Boolean;
begin
  Result := False;
  TMonitor.Enter(Self);
  try
    lCurrent := ((fState xor aOwner) and not cStateFlags) = 0;
    if lCurrent and (fQueue.Count <> 0) then
    begin
      if fQueueOwner = 0 then
        fQueueOwner := TThread.CurrentThread.ThreadID;
      aProc := fQueue.Dequeue();
      if fCurrentQueueDepth > 0 then
        Dec(fCurrentQueueDepth);
      CheckHighWater;
      TMonitor.Pulse(Self);
      Exit(True);
    end;
    if not lCurrent then
      Dec(fOrphans);
    // A newer owner may still read retired subscribers. It releases them when it leaves.
    if (fOrphans = 0) and (fRetired <> nil) and (lCurrent or not FlagOwnerLocked) then
    begin
      aRetired := fRetired;
      fRetired := nil;
    end;
    if lCurrent then
    begin
      fQueueOwner := 0;
      AtomicExchange(fState, aOwner and not cStateFlags);
      TMonitor.PulseAll(Self);
    end;
  finally
    TMonitor.Exit(Self);
  end;
end;

procedure TmaxTopicBase.DrainQueue(aOwner: Integer; aPrior: Exception);
var
  lProc: TmaxProc;
  lRetired: TArray<IInterface>;
  lFailure: Exception;
begin
  lFailure := aPrior;
  while TakeQueued(aOwner, lProc, lRetired) do
  begin
    try
      TouchMetrics;
      try
        lProc();
      finally
        // The step may hold the last reference to an event whose destructor fails.
        lProc := nil;
      end;
    except
      on e: Exception do
      begin
        // We still own the queue. Propagate the original failure after draining.
        if lFailure = nil then
          lFailure := Exception(AcquireExceptionObject)
        else if (lFailure is EmaxDispatchError) and (e is EmaxDispatchError) then
        begin
          TmaxBus.MergeDispatchError(EmaxDispatchError(e), EmaxDispatchError(lFailure));
        end else
          TmaxTopicBase.ReportAsyncError(fMetricName, e);
      end;
    end;
  end;
  // Captured objects may run user code when released, so the monitor is already free.
  lRetired := nil;
  if (lFailure <> nil) and (aPrior = nil) then
    raise lFailure;
  TouchMetrics;
end;

function TmaxTopicBase.OwnsDispatchLocked: Boolean;
var
  lFrame: PmaxInvocation;
begin
  if fQueueOwner <> 0 then
    Exit(fQueueOwner = TThread.CurrentThread.ThreadID);
  // A direct handler may have switched the topic from unbounded to Block.
  lFrame := gInvocation;
  while lFrame <> nil do
  begin
    if (lFrame.fPostingTopic = Self) and (lFrame.fPostingEpoch = Epoch) then
      Exit(True);
    lFrame := lFrame.Previous;
  end;
  Result := False;
end;

function TmaxTopicBase.AdmitQueuedItemLocked(out aDiscarded: TArray<TmaxProc>; aGeneration: PInt64): Boolean;
var
  i: Integer;
  lRemainingMs: Int64;
  lTimer: TMaxStopwatch;
  lTiming: Boolean;

  function WaitForCapacity(aTimeout: Cardinal): Boolean;
  var
    lBefore: Int64;
  begin
    lBefore := 0;
    if aGeneration <> nil then
      lBefore := aGeneration^;
    TMonitor.Wait(Self, aTimeout);
    Result := (aGeneration = nil) or (aGeneration^ = lBefore);
  end;

begin
  // A policy change wakes waiting producers. Recheck both the limit and mode every time.
  lTiming := False;
  while (fPolicy.MaxDepth > 0) and (fQueue.Count >= fPolicy.MaxDepth) do
    case fPolicy.Overflow of
      DropNewest:
        Break;
      DropOldest:
        begin
          // Replay may exceed the limit. Hold all evicted events until we leave the monitor.
          SetLength(aDiscarded, fQueue.Count - fPolicy.MaxDepth + 1);
          for i := 0 to High(aDiscarded) do
            aDiscarded[i] := fQueue.Dequeue();
          Dec(fCurrentQueueDepth, Length(aDiscarded));
          TInterlocked.Add(fDroppedTotal.Value, Int64(Length(aDiscarded)));
        end;
      Block:
        begin
          // Only the owner can make room. Reject its recursive post instead of waiting forever.
          if OwnsDispatchLocked then
            Break;
          if not WaitForCapacity(Cardinal(-1)) then
            Exit(False);
        end;
      Deadline:
        begin
          if fPolicy.DeadlineUs <= 0 then
            Break;
          if not lTiming then
          begin
            lTimer := TMaxStopwatch.StartNew;
            lTiming := True;
          end;
          lRemainingMs := 1 + (fPolicy.DeadlineUs - 1) div 1000 - lTimer.ElapsedMilliseconds;
          if lRemainingMs <= 0 then
            Break;
          if lRemainingMs > High(Integer) then
            lRemainingMs := High(Integer);
          if not WaitForCapacity(lRemainingMs) then
            Exit(False);
        end;
    end;
  Result := (fPolicy.MaxDepth <= 0) or (fQueue.Count < fPolicy.MaxDepth);
  if not Result then
    TInterlocked.Increment(fDroppedTotal.Value);
end;

function TmaxTopicBase.WithQueueDeadline(const aProc: TmaxProc): TmaxProc;
const
  cTicksPerMicrosecond = 10; // TTimeSpan ticks are 100 ns.
var
  lDeadlineUs: Int64;
  lEnqueueTimer: TMaxStopwatch;
begin
  lDeadlineUs := fPolicy.DeadlineUs;
  lEnqueueTimer := TMaxStopwatch.StartNew;
  Result :=
    procedure
    begin
      if (fPolicy.Overflow = Deadline) and (fPolicy.DeadlineUs = lDeadlineUs) and
        (lEnqueueTimer.Elapsed.Ticks div cTicksPerMicrosecond >= lDeadlineUs) then
      begin
        AddDropped;
        Exit;
      end;
      aProc();
    end;
end;

// Adds a step even to a full queue. The caller must pass aStep to FinishEnqueue after it leaves the monitor.
procedure TmaxTopicBase.EnqueueLocked(const aProc: TmaxProc; var aStep: TmaxQueuedStep);
begin
  fQueue.Enqueue(aProc);
  Inc(fCurrentQueueDepth);
  if fCurrentQueueDepth > fMaxQueueDepth then
    fMaxQueueDepth := fCurrentQueueDepth;
  CheckHighWater;
  aStep.Traced := Assigned(gDispatchTrace);
  if aStep.Traced then
  begin
    aStep.Trace := Default(TmaxDispatchTrace);
    aStep.Trace.Kind := TmaxTraceKind.TraceEnqueue;
    aStep.Trace.Topic := fMetricName;
    aStep.Trace.Delivery := TmaxDelivery.Posting;
    aStep.Trace.QueueDepth := fCurrentQueueDepth;
    aStep.Trace.SubscriberIndex := -1;
  end;
  aStep.Claimed := ClaimOrFlagLocked(aStep.Owner);
end;

procedure TmaxTopicBase.FinishEnqueue(const aStep: TmaxQueuedStep);
begin
  TouchMetrics;
  if aStep.Traced then
    TmaxTopicBase.NotifyTrace(aStep.Trace);
  if aStep.Claimed then
    DrainQueue(aStep.Owner);
end;

procedure TmaxTopicBase.FinishDetachedStep(const aStep: TmaxQueuedStep);
begin
  // A replay or a flush may also drain posts that have already returned to their callers.
  try
    FinishEnqueue(aStep);
  except
    on e: Exception do
      ReportAsyncError(fMetricName, e);
  end;
end;

procedure TmaxTopicBase.EnqueueAdmittedLocked(const aProc: TmaxProc; var aStep: TmaxQueuedStep);
begin
  if (fPolicy.Overflow = Deadline) and (fPolicy.DeadlineUs > 0) and
    (((fState and cStateBusy) <> 0) or (fQueue.Count > 0)) then
    EnqueueLocked(WithQueueDeadline(aProc), aStep)
  else
    EnqueueLocked(aProc, aStep);
end;

function TmaxTopicBase.EnqueueWithDispatchFlag(const aProc: TmaxProc; out aDispatchedInline: Boolean): Boolean;
var
  lDiscarded: TArray<TmaxProc>;
  lStep: TmaxQueuedStep;
begin
  lStep := Default(TmaxQueuedStep);
  TMonitor.Enter(Self);
  try
    Result := AdmitQueuedItemLocked(lDiscarded);
    if Result then
      EnqueueAdmittedLocked(aProc, lStep);
  finally
    TMonitor.Exit(Self);
  end;
  aDispatchedInline := lStep.Claimed;
  FinishEnqueue(lStep);
end;

procedure TmaxTopicBase.ReplayToAttributed(aBus: TObject);
begin
  // A signal topic replays while it registers the method.
end;

procedure TmaxTopicBase.SetSticky(aEnable: boolean);
begin
  fSticky := aEnable;
end;

function NameEquals(const aLeft: TmaxString; const aRight: TmaxString): boolean; inline;
begin
  Result := gTopicNames.Equals(aLeft, aRight);
end;

function TypeMetricName(const aInfo: PTypeInfo): TmaxString; inline;
begin
  Result := GetTypeName(aInfo);
end;

function NamedMetricName(const aName: TmaxString): TmaxString; inline;
var
  i: Integer;
begin
  // Fold each UTF-16 code unit like the Foundation comparer, without locale expansions.
  SetLength(Result, Length(aName));
  for i := 1 to Length(aName) do
    Result[i] := aName[i].ToUpper;
end;

function NamedTypeMetricName(const aName: TmaxString; const aInfo: PTypeInfo): TmaxString; inline;
begin
  Result := NamedMetricName(aName) + ':' + GetTypeName(aInfo);
end;

function GuidMetricName(const aGuid: TGuid): TmaxString; inline;
begin
  Result := GuidToString(aGuid);
end;

{ TmaxMetricsIndex }

constructor TmaxMetricsIndex.CreateEmpty;
begin
  inherited Create;
  SetLength(fTyped, 0);
  SetLength(fNamed, 0);
  SetLength(fNamedTyped, 0);
  SetLength(fGuid, 0);
end;

function TmaxMetricsIndex.AddTyped(const aKey: PTypeInfo; const aTopic: TmaxTopicBase): ImaxMetricsIndex;
var
  lIdx: integer;
  lLen: integer;
  lNew: TmaxMetricsIndex;
begin
  if (aKey = nil) or (aTopic = nil) then
    Exit(Self);
  for lIdx := 0 to High(fTyped) do
    if fTyped[lIdx].Key = aKey then
      Exit(Self);

  lNew := TmaxMetricsIndex.CreateEmpty;
  lNew.fNamed := fNamed;
  lNew.fNamedTyped := fNamedTyped;
  lNew.fGuid := fGuid;

  lLen := Length(fTyped);
  SetLength(lNew.fTyped, lLen + 1);
  for lIdx := 0 to lLen - 1 do
    lNew.fTyped[lIdx] := fTyped[lIdx];
  lNew.fTyped[lLen].Key := aKey;
  lNew.fTyped[lLen].Topic := aTopic;
  Result := lNew;
end;

const
  cNamedBucketCount = 32;

function NamedBucket(const aName: TmaxString): Integer;
begin
  Result := gTopicNames.GetHashCode(aName) and (cNamedBucketCount - 1);
end;

function TmaxMetricsIndex.AddNamed(const aNameKey: TmaxString; const aTopic: TmaxTopicBase): ImaxMetricsIndex;
var
  i, lBucket, lLen: Integer;
  lNew: TmaxMetricsIndex;
  lRows: TArray<TmaxNamedMetricTopic>;
begin
  if (aNameKey = '') or (aTopic = nil) then
    Exit(Self);
  lBucket := NamedBucket(aNameKey);
  if Length(fNamed) <> 0 then
    lRows := fNamed[lBucket];
  for i := 0 to High(lRows) do
    if NameEquals(lRows[i].NameKey, aNameKey) then
      Exit(Self);

  // Resize a local reference so readers retain the old bucket unchanged.
  lLen := Length(lRows);
  SetLength(lRows, lLen + 1);
  lRows[lLen].NameKey := aNameKey;
  lRows[lLen].Topic := aTopic;
  lNew := TmaxMetricsIndex.CreateEmpty;
  Result := lNew;
  lNew.fTyped := fTyped;
  lNew.fNamedTyped := fNamedTyped;
  lNew.fGuid := fGuid;
  lNew.fNamed := fNamed;
  SetLength(lNew.fNamed, cNamedBucketCount);
  lNew.fNamed[lBucket] := lRows;
end;

function TmaxMetricsIndex.AddNamedTyped(const aNameKey: TmaxString; const aKey: PTypeInfo; const aTopic: TmaxTopicBase): ImaxMetricsIndex;
var
  lIdx: integer;
  lLen: integer;
  lNew: TmaxMetricsIndex;
begin
  if (aNameKey = '') or (aKey = nil) or (aTopic = nil) then
    Exit(Self);
  for lIdx := 0 to High(fNamedTyped) do
    if NameEquals(fNamedTyped[lIdx].NameKey, aNameKey) and (fNamedTyped[lIdx].Key = aKey) then
      Exit(Self);

  lNew := TmaxMetricsIndex.CreateEmpty;
  lNew.fTyped := fTyped;
  lNew.fNamed := fNamed;
  lNew.fGuid := fGuid;

  lLen := Length(fNamedTyped);
  SetLength(lNew.fNamedTyped, lLen + 1);
  for lIdx := 0 to lLen - 1 do
    lNew.fNamedTyped[lIdx] := fNamedTyped[lIdx];
  lNew.fNamedTyped[lLen].NameKey := aNameKey;
  lNew.fNamedTyped[lLen].Key := aKey;
  lNew.fNamedTyped[lLen].Topic := aTopic;
  Result := lNew;
end;

function TmaxMetricsIndex.AddGuid(const aKey: TGuid; const aTopic: TmaxTopicBase): ImaxMetricsIndex;
var
  lIdx: integer;
  lLen: integer;
  lNew: TmaxMetricsIndex;
begin
  if (aTopic = nil) or IsEqualGUID(aKey, cGuidNull) then
    Exit(Self);
  for lIdx := 0 to High(fGuid) do
    if IsEqualGUID(fGuid[lIdx].Key, aKey) then
      Exit(Self);

  lNew := TmaxMetricsIndex.CreateEmpty;
  lNew.fTyped := fTyped;
  lNew.fNamed := fNamed;
  lNew.fNamedTyped := fNamedTyped;

  lLen := Length(fGuid);
  SetLength(lNew.fGuid, lLen + 1);
  for lIdx := 0 to lLen - 1 do
    lNew.fGuid[lIdx] := fGuid[lIdx];
  lNew.fGuid[lLen].Key := aKey;
  lNew.fGuid[lLen].Topic := aTopic;
  Result := lNew;
end;

function TmaxMetricsIndex.GetStatsForType(const aKey: PTypeInfo): TmaxTopicStats;
var
  lIdx: integer;
begin
  FillChar(Result, SizeOf(Result), 0);
  if aKey = nil then
    Exit;
  for lIdx := 0 to High(fTyped) do
    if fTyped[lIdx].Key = aKey then
      Exit(fTyped[lIdx].Topic.GetStats);
end;

function TmaxMetricsIndex.GetStatsGuid(const aKey: TGuid): TmaxTopicStats;
var
  lIdx: integer;
begin
  FillChar(Result, SizeOf(Result), 0);
  if IsEqualGUID(aKey, cGuidNull) then
    Exit;
  for lIdx := 0 to High(fGuid) do
    if IsEqualGUID(fGuid[lIdx].Key, aKey) then
      Exit(fGuid[lIdx].Topic.GetStats);
end;

procedure AccumulateStats(var aTotal: TmaxTopicStats; const aStats: TmaxTopicStats); inline;
begin
  Inc(aTotal.PostsTotal, aStats.PostsTotal);
  Inc(aTotal.DeliveredTotal, aStats.DeliveredTotal);
  Inc(aTotal.DroppedTotal, aStats.DroppedTotal);
  Inc(aTotal.ExceptionsTotal, aStats.ExceptionsTotal);
  if aStats.MaxQueueDepth > aTotal.MaxQueueDepth then
    aTotal.MaxQueueDepth := aStats.MaxQueueDepth;
  Inc(aTotal.CurrentQueueDepth, aStats.CurrentQueueDepth);
end;

function TmaxMetricsIndex.GetStatsNamed(const aNameKey: TmaxString): TmaxTopicStats;
var
  i: Integer;
  lRows: TArray<TmaxNamedMetricTopic>;
begin
  Result := Default(TmaxTopicStats);
  if aNameKey = '' then
    Exit;
  if Length(fNamed) <> 0 then
  begin
    lRows := fNamed[NamedBucket(aNameKey)];
    for i := 0 to High(lRows) do
      if NameEquals(lRows[i].NameKey, aNameKey) then
      begin
        Result := lRows[i].Topic.GetStats;
        Break;
      end;
  end;
  for i := 0 to High(fNamedTyped) do
    if NameEquals(fNamedTyped[i].NameKey, aNameKey) then
      AccumulateStats(Result, fNamedTyped[i].Topic.GetStats);
end;

function TmaxMetricsIndex.GetTotals: TmaxTopicStats;
var
  i, j: Integer;
begin
  Result := Default(TmaxTopicStats);
  for i := 0 to High(fTyped) do
    AccumulateStats(Result, fTyped[i].Topic.GetStats);
  for i := 0 to High(fNamed) do
    for j := 0 to High(fNamed[i]) do
      AccumulateStats(Result, fNamed[i][j].Topic.GetStats);
  for i := 0 to High(fNamedTyped) do
    AccumulateStats(Result, fNamedTyped[i].Topic.GetStats);
  for i := 0 to High(fGuid) do
    AccumulateStats(Result, fGuid[i].Topic.GetStats);
end;

{ TLaneQueue<T> }

destructor TLaneQueue<t>.Destroy;
var
  lNext: TLaneChunk<t>;
begin
  while fHead <> nil do
  begin
    lNext := fHead.fNext;
    fHead.Free;
    fHead := lNext;
  end;
  inherited;
end;

procedure TLaneQueue<t>.AppendLocked(const aValue: t; aPost, aIndex: Integer);
var
  lCapacity: Integer;
  lChunk: TLaneChunk<t>;
begin
  if (fTail = nil) or (fTail.fCount = Length(fTail.fItems)) then
  begin
    lCapacity := cFirstCapacity;
    if fTail <> nil then
    begin
      lCapacity := Length(fTail.fItems) * 4;
      if lCapacity > cMaxCapacity then
        lCapacity := cMaxCapacity;
    end;
    lChunk := TLaneChunk<t>.Create;
    SetLength(lChunk.fItems, lCapacity);
    if fTail = nil then
      fHead := lChunk
    else
      AtomicExchange(Pointer(fTail.fNext), Pointer(lChunk));
    fTail := lChunk;
  end;
  fTail.fItems[fTail.fCount].Value := aValue;
  fTail.fItems[fTail.fCount].Post := aPost;
  fTail.fItems[fTail.fCount].Index := aIndex;
  // The consumer reads the value only after it sees the new count.
  AtomicIncrement(fTail.fCount);
end;

// Reuses the last chunk of an empty lane that no worker holds.
procedure TLaneQueue<t>.RewindLocked;
begin
  if Length(fTail.fItems) > cKeptCapacity then
  begin
    fHead := nil;
    FreeAndNil(fTail);
  end else begin
    fTail.fCount := 0;
    fTail.fTaken := 0;
  end;
end;

function TLaneQueue<t>.HasMore: Boolean;
begin
  Result := (fHead.fTaken < fHead.fCount) or (fHead.fNext <> nil);
end;

function TLaneQueue<t>.TryTake(aMonitor: TObject): Boolean;
var
  lChunk: TLaneChunk<t>;
  lTaken: Integer;
begin
  while True do
  begin
    lChunk := fHead;
    lTaken := lChunk.fTaken;
    if lTaken < lChunk.fCount then
    begin
      fItem := lTaken;
      // Close takes the remaining values by moving the same cursor.
      Exit(AtomicCmpExchange(lChunk.fTaken, lTaken + 1, lTaken) = lTaken);
    end;
    if lChunk.fNext = nil then
      Exit(False);
    // A linked chunk is complete, but its last values may have arrived after our first look.
    if lTaken < lChunk.fCount then
      Continue;
    TmaxTopicBase.EnterBusy(aMonitor);
    try
      if fClosed <> 0 then
        Exit(False);
      fHead := lChunk.fNext;
    finally
      TMonitor.Exit(aMonitor);
    end;
    lChunk.Free;
  end;
end;

procedure TLaneQueue<t>.ReleaseItem;
begin
  fHead.fItems[fItem].Value := Default(t);
end;

// Swaps the taken value with an empty item. No code of the payload runs, so this is safe under the monitor.
// Even an empty record can own something, so neither side may be overwritten.
procedure TLaneQueue<t>.MoveItemTo(var aItem: TLaneItem<t>);
var
  i, lValue: Integer;
  lSource, lTarget: PInteger;
begin
  if System.HasWeakRef(t) then
  begin
    aItem := fHead.fItems[fItem];
    ReleaseItem;
  end else begin
    // The Integer fields of an item make its size a multiple of four.
    lSource := PInteger(@fHead.fItems[fItem]);
    lTarget := PInteger(@aItem);
    for i := 1 to SizeOf(TLaneItem<t>) div SizeOf(Integer) do
    begin
      lValue := lTarget^;
      lTarget^ := lSource^;
      lSource^ := lValue;
      Inc(lSource);
      Inc(lTarget);
    end;
  end;
end;

procedure TLaneQueue<t>.CloseLocked(var aReleased: TArray<t>);
var
  i, lCount, lTaken: Integer;
  lChunk: TLaneChunk<t>;
begin
  AtomicExchange(fClosed, 1);
  lChunk := fHead;
  while lChunk <> nil do
  begin
    lTaken := AtomicExchange(lChunk.fTaken, MaxInt);
    lCount := Length(aReleased);
    if lTaken < lChunk.fCount then
      SetLength(aReleased, lCount + lChunk.fCount - lTaken);
    for i := lTaken to lChunk.fCount - 1 do
    begin
      aReleased[lCount + i - lTaken] := lChunk.fItems[i].Value;
      lChunk.fItems[i].Value := Default(t);
    end;
    lChunk := lChunk.fNext;
  end;
end;

{ TLaneCrew<T> }

constructor TLaneCrew<t>.Create;
begin
  inherited Create;
  fLimit := TThread.ProcessorCount;
  if fLimit < cMinLimit then
    fLimit := cMinLimit;
end;

destructor TLaneCrew<t>.Destroy;
begin
  ReleaseLanes;
  inherited;
end;

procedure TLaneCrew<t>.ReleaseLanes;
var
  lLane: TLaneQueue<t>;
begin
  while fFirst <> nil do
  begin
    lLane := fFirst;
    fFirst := lLane.fNextLane;
    lLane._Release;
  end;
end;

procedure TLaneCrew<t>.LinkLocked(aLane: TLaneQueue<t>);
begin
  aLane.fNextLane := nil;
  if fFirst = nil then
    fFirst := aLane
  else
    fLast.fNextLane := aLane;
  fLast := aLane;
end;

procedure TLaneCrew<t>.AppendLocked(aLane: TLaneQueue<t>; const aValue: t; aPost, aIndex: Integer);
begin
  // A replay belongs to no list.
  if aPost = cReplay then
    aIndex := -1;
  aLane.AppendLocked(aValue, aPost, aIndex);
  if aLane.fHeld then
    Exit;
  aLane._AddRef;
  HoldLocked(aLane);
  LinkLocked(aLane);
end;

procedure TLaneCrew<t>.HoldLocked(aLane: TLaneQueue<t>);
begin
  aLane.fHeld := True;
  aLane.fPreviousHeld := nil;
  aLane.fNextHeld := fHeldLanes;
  if fHeldLanes <> nil then
    fHeldLanes.fPreviousHeld := aLane;
  fHeldLanes := aLane;
end;

procedure TLaneCrew<t>.UnholdLocked(aLane: TLaneQueue<t>);
begin
  aLane.fHeld := False;
  if aLane.fPreviousHeld = nil then
    fHeldLanes := aLane.fNextHeld
  else
    aLane.fPreviousHeld.fNextHeld := aLane.fNextHeld;
  if aLane.fNextHeld <> nil then
    aLane.fNextHeld.fPreviousHeld := aLane.fPreviousHeld;
end;

// Zero names no post.
function TLaneCrew<t>.NextPostLocked: Integer;
begin
  fPosts := fPosts mod MaxInt + 1;
  Result := fPosts;
end;

// True obliges the caller to submit one worker.
function TLaneCrew<t>.GrantLocked: Boolean;
begin
  Result := (fFirst <> nil) and (fClosed = 0) and (fWorkers < fLimit) and
    (AtomicCmpExchange(fSearching, 1, 0) = 0);
  if Result then
    Inc(fWorkers);
end;

// Hands over the next waiting lane with one reference. A Parallel lane comes with its value and stays available.
function TLaneCrew<t>.TakeLocked(aMonitor: TObject; var aItem: TLaneItem<t>): TLaneQueue<t>;
begin
  Result := fFirst;
  if Result = nil then
    Exit;
  fFirst := Result.fNextLane;
  if Result.fMode <> Parallel then
    Exit;
  // A waiting lane always holds a value.
  Result.TryTake(aMonitor);
  Result.MoveItemTo(aItem);
  Result._AddRef;
  if ReturnLocked(Result) then
    Result._Release;
end;

// True when the lane is idle and the caller must release its reference.
function TLaneCrew<t>.ReturnLocked(aLane: TLaneQueue<t>): Boolean;
begin
  Result := not aLane.HasMore;
  if Result then
  begin
    UnholdLocked(aLane);
    aLane.RewindLocked;
  end else
    LinkLocked(aLane);
end;

procedure TLaneCrew<t>.CloseLocked(var aReleased: TArray<t>);
var
  lLane: TLaneQueue<t>;
begin
  AtomicExchange(fClosed, 1);
  lLane := fHeldLanes;
  while lLane <> nil do
  begin
    lLane.CloseLocked(aReleased);
    lLane := lLane.fNextHeld;
  end;
end;

{ TTypedTopic<T> }

constructor TTypedTopic<t>.Create;
begin
  inherited Create;
  fDeferredActive := False;
  fDeferredBatches := TQueue<IDeferredBatch>.Create;
  fNextToken := 1;
  fStickyFast := 0;
  fHasDeferredFast := 0;
  fCoalesceFast := 0;
end;

procedure TTypedTopic<t>.ReplaceSubsLocked(const aSubs: TArray<TTypedSubscriber<t>>);
var
  lRetired: TRetiredSubscribers<t>;
  lStorage: IInterface;
  lSubs: TArray<TTypedSubscriber<t>>;
  lDeferred: Boolean;
begin
  lSubs := aSubs;
  lDeferred := HasDeferredLocked(lSubs);
  // A dispatcher reads the list before the flag. It must never see a deferred subscriber with the flag down.
  if lDeferred then
    AtomicExchange(fHasDeferredFast, 1);
  // Dispatchers read this field without the monitor. A plain array assignment stores nil first on 64-bit targets.
  Pointer(lSubs) := AtomicExchange(Pointer(fSubs), Pointer(lSubs));
  // Keep the replaced array until every dispatcher that can still read it has left.
  if lSubs <> nil then
  begin
    lRetired := TRetiredSubscribers<t>.Create;
    lStorage := lRetired;
    lRetired.fSubs := lSubs;
  end;
  if not lDeferred then
    AtomicExchange(fHasDeferredFast, 0);
  if lStorage <> nil then
    RetireLocked(lStorage);
end;

function TTypedTopic<t>.AllowsDirect(aVersion: Integer): Boolean;
begin
  Result := (fAttributedVersion = aVersion) and (fStickyFast = 0) and (fCoalesceFast = 0) and (fPolicy.MaxDepth = 0);
end;

function TTypedTopic<t>.HasDeferredLocked(const aSubs: TArray<TTypedSubscriber<t>>): Boolean;
var
  lIdx: integer;
begin
  Result := False;
  fAsyncOnly := aSubs <> nil;
  for lIdx := 0 to High(aSubs) do
  begin
    Result := Result or (aSubs[lIdx].Mode <> Posting) or (aSubs[lIdx].MailboxInternal <> nil);
    if aSubs[lIdx].Lane = nil then
      fAsyncOnly := False;
  end;
end;

procedure TTypedTopic<t>.PruneDeadLocked;
var
  lNeedsPrune: boolean;
  lIdx, lCount, lOut: integer;
  lCopy: TArray<TTypedSubscriber<t>>;
  lKeep: boolean;
begin
  lCount := length(fSubs);
  if lCount = 0 then
    exit;
  lNeedsPrune := False;
  for lIdx := 0 to lCount - 1 do
    if (not fSubs[lIdx].Target.IsAlive) or
      (assigned(fSubs[lIdx].State) and not fSubs[lIdx].State.IsActive) then
    begin
      lNeedsPrune := True;
      break;
    end;
  if not lNeedsPrune then
    exit;
  SetLength(lCopy, lCount);
  lOut := 0;
  for lIdx := 0 to lCount - 1 do
  begin
    lKeep := fSubs[lIdx].Target.IsAlive;
    if lKeep and assigned(fSubs[lIdx].State) then
      lKeep := fSubs[lIdx].State.IsActive;
    if lKeep then
    begin
      lCopy[lOut] := fSubs[lIdx];
      Inc(lOut);
    end
    else if assigned(fSubs[lIdx].State) then
      fSubs[lIdx].State.Deactivate;
  end;
  SetLength(lCopy, lOut);
  ReplaceSubsLocked(lCopy);
end;

function TTypedTopic<t>.Add(const aHandler: TmaxProcOf<t>; aMode: TmaxDelivery; out aState: ImaxSubscriptionState;
  const aTarget: TObject = nil; aTrackWeakTarget: boolean = True; const aMailbox: ImaxMailbox = nil;
  const aMailboxInternal: ImaxBusMailbox = nil; const aMailboxCoalesceKeyOf: TmaxKeyFunc<t> = nil): TmaxSubscriptionToken;
var
  lSub: TTypedSubscriber<t>;
begin
  lSub := RegisterSubscriber(aHandler, aMode, aTarget, aTrackWeakTarget, aMailbox, aMailboxInternal, aMailboxCoalesceKeyOf);
  aState := lSub.State;
  Result := lSub.Token;
end;

function TTypedTopic<t>.RegisterSubscriber(const aHandler: TmaxProcOf<t>; aMode: TmaxDelivery; const aTarget: TObject;
      aTrackWeakTarget: Boolean; const aMailbox: ImaxMailbox;
  const aMailboxInternal: ImaxBusMailbox; const aMailboxCoalesceKeyOf: TmaxKeyFunc<t>): TTypedSubscriber<t>;
var
  lNew: TArray<TTypedSubscriber<t>>;
  lSub: TTypedSubscriber<t>;
  lStateObj: TmaxSubscriptionState;
begin
  TMonitor.Enter(Self);
  try
    PruneDeadLocked;
    lSub.Handler := aHandler;
    lSub.Mode := aMode;
    lSub.Token := NextTokenLocked;
    lSub.Attributed := False;
    if aTrackWeakTarget then
      lSub.Target := TmaxWeakTarget.Create(aTarget) // store weak target when available (object-method overload)
    else
      lSub.Target := TmaxWeakTarget.CreateStrong(aTarget);
    lSub.Mailbox := aMailbox;
    lSub.MailboxCoalesceKeyOf := aMailboxCoalesceKeyOf;
    lSub.MailboxInternal := aMailboxInternal;
    lStateObj := TmaxSubscriptionState.Create;
    lSub.State := lStateObj;
    lSub.StateObj := lStateObj;
    AttachLaneLocked(lSub);
    lNew := copy(fSubs);
    Insert(lSub, lNew, FindAttributedLocked(nil));
    ReplaceSubsLocked(lNew);
    Result := lSub;
  finally
    TMonitor.Exit(Self);
  end;
end;

procedure TTypedTopic<t>.RemoveByToken(aToken: TmaxSubscriptionToken);
var
  lCount, lIdx, lOut: integer;
  lNew, lPrevious: TArray<TTypedSubscriber<t>>;
begin
  TMonitor.Enter(Self);
  try
    // A handler or mailbox can run cleanup code when the old list is released.
    lPrevious := fSubs;
    PruneDeadLocked;
    lCount := length(fSubs);
    if lCount = 0 then
      exit;
    lNew := nil;
    SetLength(lNew, lCount);
    lOut := 0;
    for lIdx := 0 to lCount - 1 do
      if fSubs[lIdx].Token <> aToken then
      begin
        lNew[lOut] := fSubs[lIdx];
        Inc(lOut);
      end
      else if assigned(fSubs[lIdx].State) then
        fSubs[lIdx].State.Deactivate;
    if lOut = lCount then
    begin
      SetLength(lNew, 0);
      exit;
    end;
    SetLength(lNew, lOut);
    ReplaceSubsLocked(lNew);
  finally
    TMonitor.Exit(Self);
    lPrevious := nil;
  end;
end;

function TTypedTopic<t>.Snapshot: TArray<TTypedSubscriber<t>>;
begin
  TMonitor.Enter(Self);
  try
    Result := fSubs;
  finally
    TMonitor.Exit(Self);
  end;
end;

function TTypedTopic<t>.CacheAndSnapshot(const aEvent: t): TArray<TTypedSubscriber<t>>;
var
  lPrevious: t;
begin
  TMonitor.Enter(Self);
  try
    Result := fSubs;
    CacheLocked(aEvent, lPrevious);
  finally
    TMonitor.Exit(Self);
  end;
end;

function TTypedTopic<t>.SnapshotAndTryBeginDirectDispatch(const aEvent: t; out aSubs: TArray<TTypedSubscriber<t>>;
  out aOwner: Integer): boolean;
var
  lEmitTrace: boolean;
  lPrevious: t;
  lTrace: TmaxDispatchTrace;
begin
  lEmitTrace := False;
  TMonitor.Enter(Self);
  try
    aSubs := fSubs;
    Result := (Length(aSubs) <> 0) and (fPolicy.MaxDepth = 0) and (fQueue.Count = 0) and TryClaim(aOwner);
    if Result then
      fQueueOwner := TThread.CurrentThread.ThreadID;
    // Queued posts take their snapshot and update the cache only after admission.
    if Result or (Length(aSubs) = 0) then
      CacheLocked(aEvent, lPrevious);
    if Result and Assigned(gDispatchTrace) then
    begin
      lTrace := Default(TmaxDispatchTrace);
      lTrace.Kind := TmaxTraceKind.TraceEnqueue;
      lTrace.Topic := fMetricName;
      lTrace.Delivery := TmaxDelivery.Posting;
      lTrace.QueueDepth := fCurrentQueueDepth;
      lTrace.SubscriberIndex := -1;
      lEmitTrace := True;
    end;
  finally
    TMonitor.Exit(Self);
  end;
  if lEmitTrace then
    TmaxTopicBase.NotifyTrace(lTrace);
  try
    lPrevious := Default(t);
  except
    on e: Exception do
    begin
      // The caller never learns about its claim, so end it here.
      if Result then
        DrainQueue(aOwner, e);
      raise;
    end;
  end;
end;

procedure TTypedTopic<t>.AttachLaneLocked(var aSub: TTypedSubscriber<t>);
var
  lLane: TLaneQueue<t>;
begin
  aSub.Lane := nil;
  if not (aSub.Mode in [Async, Parallel]) or (aSub.MailboxInternal <> nil) then
    Exit;
  lLane := TLaneQueue<t>.Create;
  aSub.LaneRef := lLane;
  aSub.Lane := lLane;
  lLane.fHandler := aSub.Handler;
  lLane.fMode := aSub.Mode;
  lLane.fToken := aSub.Token;
  lLane.fTarget := aSub.Target;
  lLane.fState := aSub.State;
  lLane.fStateObj := aSub.StateObj;
  // ResetTopic starts a new epoch, so the handlers of a cleared lane count for nothing.
  lLane.fEpoch := Epoch;
  if fCrew = nil then
  begin
    fCrew := TLaneCrew<t>.Create;
    fCrewRef := fCrew;
  end;
end;

function TTypedTopic<t>.NextTokenLocked: TmaxSubscriptionToken;
begin
  if fNextToken = 0 then
    fNextToken := 1;
  Result := fNextToken;
  Inc(fNextToken);
end;

// Finds one attributed subscriber, or the first one for nil. Returns the list length when there is none.
function TTypedTopic<t>.FindAttributedLocked(aState: TmaxSubscriptionState; aFrom: Integer): Integer;
begin
  Result := aFrom;
  while (Result < Length(fSubs)) and
    (not fSubs[Result].Attributed or ((aState <> nil) and (fSubs[Result].StateObj <> aState))) do
    Inc(Result);
end;

function TTypedTopic<t>.NewAttributedLocked(const aEntry: TmaxAutoBridgeSnapshot): TTypedSubscriber<t>;
var
  lMethod: TMethod;
begin
  lMethod := aEntry.MethodPtr;
  Result := Default(TTypedSubscriber<t>);
  // The method pointer must match the receiver's parameter passing convention.
  if not (pfConst in aEntry.ParamFlags) then
    Result.Handler :=
      procedure(const aValue: t)
      begin
        TValueMethod(lMethod)(aValue);
      end
  else if pfReference in aEntry.ParamFlags then
    Result.Handler :=
      procedure(const aValue: t)
      begin
        TReferenceMethod(lMethod)(aValue);
      end
  else
    Result.Handler :=
      procedure(const aValue: t)
      begin
        TmaxObjProcOf<t>(lMethod)(aValue);
      end;
  Result.Mode := aEntry.Mode;
  Result.Token := NextTokenLocked;
  Result.Target := aEntry.Target;
  Result.State := aEntry.State;
  Result.StateObj := aEntry.StateObj;
  Result.Attributed := True;
  AttachLaneLocked(Result);
end;

// Returns the subscribers that were not in the list before.
function TTypedTopic<t>.AdoptAttributedLocked(const aEntries: TArray<TmaxAutoBridgeSnapshot>;
  aVersion: Integer): TArray<TTypedSubscriber<t>>;
var
  i, lCount, lIndex, lNext: Integer;
  lNew: TArray<TTypedSubscriber<t>>;
begin
  Result := nil;
  // Another post may have brought a newer list.
  if aVersion - fAttributedVersion <= 0 then
    Exit;
  lCount := FindAttributedLocked(nil);
  if (lCount < Length(fSubs)) or (aEntries <> nil) then
  begin
    lNext := lCount;
    lNew := Copy(fSubs, 0, lCount);
    SetLength(lNew, lCount + Length(aEntries));
    for i := 0 to High(aEntries) do
    begin
      if not aEntries[i].StateObj.IsActive then
        Continue;
      // Both lists are in registration order, so the search never has to go back.
      lIndex := FindAttributedLocked(aEntries[i].StateObj, lNext);
      // Keep the lane of a known subscriber, because it may still hold values.
      if lIndex < Length(fSubs) then
      begin
        lNew[lCount] := fSubs[lIndex];
        lNext := lIndex + 1;
      end else begin
        lNew[lCount] := NewAttributedLocked(aEntries[i]);
        Result := Result + [lNew[lCount]];
      end;
      Inc(lCount);
    end;
    SetLength(lNew, lCount);
    ReplaceSubsLocked(lNew);
  end;
  // Direct posts read the version before the list.
  AtomicExchange(fAttributedVersion, aVersion);
end;

procedure TTypedTopic<t>.ReplayToAttributed(aBus: TObject);
begin
  // Without a retained event the next post can take over the new methods.
  if fStickyFast <> 0 then
    TmaxBus(aBus).SyncAttributed<t>(Self);
end;

function TTypedTopic<t>.EnqueueDeferredBatch(const aBatch: IDeferredBatch; out aEpoch: Integer): boolean;
begin
  Result := False;
  TMonitor.Enter(Self);
  try
    aEpoch := fDeferredEpoch;
    if not fDeferredActive then
    begin
      fDeferredActive := True;
      Exit(True);
    end;
    fDeferredBatches.Enqueue(aBatch);
  finally
    TMonitor.Exit(Self);
  end;
end;

function TTypedTopic<t>.CompleteDeferredBatch(aEpoch: Integer; out aNextBatch: IDeferredBatch): boolean;
begin
  aNextBatch := nil;
  TMonitor.Enter(Self);
  try
    if aEpoch <> fDeferredEpoch then
      Exit(False);
    if fDeferredBatches.Count = 0 then
    begin
      fDeferredActive := False;
      Exit(False);
    end;
    aNextBatch := fDeferredBatches.Dequeue();
    Result := True;
  finally
    TMonitor.Exit(Self);
  end;
end;

procedure TTypedTopic<t>.RemoveByTarget(const aTarget: TObject);
var
  lCount, lIdx, lOut: integer;
  lNew, lPrevious: TArray<TTypedSubscriber<t>>;
begin
  if aTarget = nil then
    exit;
  TMonitor.Enter(Self);
  try
    // A handler or mailbox can run cleanup code when the old list is released.
    lPrevious := fSubs;
    PruneDeadLocked;
    lCount := length(fSubs);
    if lCount = 0 then
      exit;
    lNew := nil;
    SetLength(lNew, lCount);
    lOut := 0;
    for lIdx := 0 to lCount - 1 do
      // AutoUnsubscribe removes attributed subscribers.
      if fSubs[lIdx].Attributed or not fSubs[lIdx].Target.Matches(aTarget) then
      begin
        lNew[lOut] := fSubs[lIdx];
        Inc(lOut);
      end
      else if assigned(fSubs[lIdx].State) then
        fSubs[lIdx].State.Deactivate;
    if lOut <> lCount then
    begin
      SetLength(lNew, lOut);
      ReplaceSubsLocked(lNew);
    end;
  finally
    TMonitor.Exit(Self);
    lPrevious := nil;
  end;
end;

procedure TTypedTopic<t>.SetSticky(aEnable: boolean);
var
  lPrevious: TArray<t>;
begin
  TMonitor.Enter(Self);
  try
    inherited SetSticky(aEnable);
    if not aEnable then
    begin
      lPrevious := fLast;
      fLast := nil;
    end;
    TInterlocked.Exchange(fStickyFast, Ord(aEnable));
  finally
    TMonitor.Exit(Self);
  end;
  lPrevious := nil;
end;

function TTypedTopic<t>.DetachPendingLocked: TDictionary<TmaxString, TPendingEvent<t>>;
begin
  Inc(fCoalesceEpoch);
  if fFlushScheduled then
    TMonitor.PulseAll(Self);
  fFlushScheduled := False;
  if fSelecting <> nil then
    fSelecting.Clear;
  Result := fPending;
  fPending := nil;
end;

function TTypedTopic<t>.DetachSubscribersLocked: TArray<TTypedSubscriber<t>>;
var
  i: Integer;
begin
  Result := fSubs;
  for i := 0 to High(Result) do
    if Result[i].State <> nil then
      Result[i].State.Deactivate;
  ReplaceSubsLocked(nil);
end;

procedure TTypedTopic<t>.ResetTopic;
var
  lBatches: TQueue<IDeferredBatch>;
  lPending: TDictionary<TmaxString, TPendingEvent<t>>;
  lDiscarded: TmaxProcQueue;
  lCrewRef: IInterface;
  lPrevious, lUndelivered: TArray<t>;
  lRemoved: TArray<TTypedSubscriber<t>>;
begin
  lBatches := nil;
  TMonitor.Enter(Self);
  try
    lCrewRef := fCrewRef;
    if fCrew <> nil then
      fCrew.CloseLocked(lUndelivered);
    fCrew := nil;
    fCrewRef := nil;
    // Deactivate old subscribers before publishing the new epoch.
    lRemoved := DetachSubscribersLocked;
    ResetLocked(lDiscarded);
    lPending := DetachPendingLocked;
    lPrevious := fLast;
    fLast := nil;
    TInterlocked.Exchange(fStickyFast, Ord(fSticky));
    fDeferredActive := False;
    Inc(fDeferredEpoch);
    if fDeferredBatches.Count > 0 then
    begin
      lBatches := fDeferredBatches;
      fDeferredBatches := TQueue<IDeferredBatch>.Create;
    end;
  finally
    TMonitor.Exit(Self);
  end;

  try
    lPending.Free;
  finally
    try
      lDiscarded.Free;
    finally
      lBatches.Free;
    end;
  end;
  lRemoved := nil;
  // No worker touches the list of a closed crew.
  if lCrewRef <> nil then
    (lCrewRef as TLaneCrew<t>).ReleaseLanes;
  lPrevious := nil;
  lUndelivered := nil;
end;

// The caller releases the previous event after it leaves the monitor. Its destructor may use the bus.
procedure TTypedTopic<t>.CacheLocked(const aEvent: t; var aPrevious: t);
begin
  if not fSticky then
    Exit;
  if fLast = nil then
    SetLength(fLast, 1)
  else
    aPrevious := fLast[0];
  fLast[0] := aEvent;
end;

function TTypedTopic<t>.TryGetCached(out aEvent: t): boolean;
begin
  if TInterlocked.CompareExchange(fStickyFast, 0, 0) = 0 then
    Exit(False);
  TMonitor.Enter(Self);
  try
    Result := fSticky and (fLast <> nil);
    if Result then
      aEvent := fLast[0];
  finally
    TMonitor.Exit(Self);
  end;
end;

function TTypedTopic<t>.HasDeferredSubscribers: boolean;
begin
  Result := TInterlocked.CompareExchange(fHasDeferredFast, 0, 0) <> 0;
end;

procedure TTypedTopic<t>.SetCoalesce(const aKeyOf: TmaxKeyFunc<t>; aWindowUs: Integer);
var
  lPending: TDictionary<TmaxString, TPendingEvent<t>>;
  lOldKey: TmaxKeyFunc<t>;
begin
  TMonitor.Enter(Self);
  try
    lPending := DetachPendingLocked;
    lOldKey := fKeyFunc;
    fKeyFunc := aKeyOf;
    if aWindowUs < 0 then
      aWindowUs := 0;
    fWindowUs := aWindowUs;
    TInterlocked.Exchange(fCoalesceFast, Ord(Assigned(aKeyOf)));
  finally
    TMonitor.Exit(Self);
  end;
  // Release previous payloads and selector captures outside the topic monitor.
  lPending.Free;
  lOldKey := nil;
end;

function TTypedTopic<t>.HasCoalesce: boolean;
begin
  Result := TInterlocked.CompareExchange(fCoalesceFast, 0, 0) <> 0;
end;

function TTypedTopic<t>.AddPending(const aEvent: t; const aSubs: TArray<TTypedSubscriber<t>>; out aEpoch: Int64;
  out aWindowUs: Integer): Boolean;
begin
  SelectPending(aEvent, aSubs, False, aEpoch, aWindowUs, Result);
end;

function TTypedTopic<t>.SelectPending(const aEvent: t; const aSubs: TArray<TTypedSubscriber<t>>; aSnapshot: Boolean;
  out aEpoch: Int64; out aWindowUs: Integer; out aSchedule: Boolean): Boolean;
var
  lPending: TPendingEvent<t>;
  lKeyFunc: TmaxKeyFunc<t>;
  lKey: TmaxString;
  lOldValue: t;
  lReady: Boolean;
begin
  aSchedule := False;
  TMonitor.Enter(Self);
  try
    aEpoch := fCoalesceEpoch;
    aWindowUs := fWindowUs;
    lKeyFunc := fKeyFunc;
    Result := Assigned(lKeyFunc);
    if not Result then
      Exit;
    if aSnapshot then
    begin
      CacheLocked(aEvent, lOldValue);
      lPending.Subs := fSubs;
      if Length(lPending.Subs) = 0 then
        Exit;
    end else
      lPending.Subs := aSubs;
    // Reserve the order with the snapshot, before the selector can post again.
    Inc(fPendingOrder);
    lPending.Order := fPendingOrder;
    if fSelecting = nil then
      fSelecting := TList<Int64>.Create;
    fSelecting.Add(lPending.Order);
  finally
    TMonitor.Exit(Self);
  end;

  lReady := False;
  try
    lKey := lKeyFunc(aEvent);
    lPending.Value := aEvent;
    lReady := True;
  finally
    CompleteSelection(aEpoch, lPending, lKey, lReady, aSchedule);
  end;
end;

procedure TTypedTopic<t>.CompleteSelection(aEpoch: Int64; const aPending: TPendingEvent<t>; const aKey: TmaxString;
  aReady: Boolean; out aSchedule: Boolean);
var
  lPrevious: TPendingEvent<t>;
begin
  aSchedule := False;
  TMonitor.Enter(Self);
  try
    if aEpoch <> fCoalesceEpoch then
      Exit;
    fSelecting.Remove(aPending.Order);
    if aReady then
    begin
      if fPending = nil then
        fPending := TDictionary<TmaxString, TPendingEvent<t>>.Create;
      // Hold a displaced payload until the monitor is free.
      if not fPending.TryGetValue(aKey, lPrevious) or (lPrevious.Order < aPending.Order) then
        fPending.AddOrSetValue(aKey, aPending);
    end;
    // A timer may have left newer values waiting for this selector, even if it failed.
    aSchedule := not fFlushScheduled and (fPending <> nil) and (fPending.Count > 0);
    if aSchedule then
      fFlushScheduled := True;
  finally
    TMonitor.Exit(Self);
  end;
end;

function TTypedTopic<t>.TakePendingLocked(aEpoch: Int64; out aEvents: TArray<TPendingEvent<t>>): Boolean;
var
  lKey: TmaxString;
  lCount: Integer;
begin
  aEvents := nil;
  if fCoalesceEpoch <> aEpoch then
    Exit(False);
  fFlushScheduled := False;
  if (fPending = nil) or (fPending.Count = 0) then
    Exit(False);
  if fSelecting.Count = 0 then
  begin
    aEvents := fPending.Values.ToArray;
    fPending.Clear;
  end else begin
    // Only a prefix can be delivered before the oldest unfinished selector.
    SetLength(aEvents, fPending.Count);
    lCount := 0;
    for lKey in fPending.Keys.ToArray do
      if fPending[lKey].Order < fSelecting.First then
      begin
        aEvents[lCount] := fPending[lKey];
        Inc(lCount);
        fPending.Remove(lKey);
      end;
    SetLength(aEvents, lCount);
  end;
  Result := Length(aEvents) > 0;
end;

class procedure TTypedTopic<t>.SortPending(var aEvents: TArray<TPendingEvent<t>>);
begin
  // The dictionary has no useful order. The receivers expect the order of the posts.
  TArray.Sort<TPendingEvent<t>>(aEvents, TComparer<TPendingEvent<t>>.Construct(
    function(const aLeft, aRight: TPendingEvent<t>): Integer
    begin
      Result := Ord(aLeft.Order > aRight.Order) - Ord(aLeft.Order < aRight.Order);
    end));
end;

function TTypedTopic<t>.PopAllPendingForEpoch(aEpoch: Int64; out aEvents: TArray<TPendingEvent<t>>): Boolean;
begin
  TMonitor.Enter(Self);
  try
    Result := TakePendingLocked(aEpoch, aEvents);
  finally
    TMonitor.Exit(Self);
  end;
  if Result then
    SortPending(aEvents);
end;

// Reserve the batch's place in the queue before sorting. While we wait for capacity,
// keep the timer claimed so a second window cannot pass us.
function TTypedTopic<t>.QueueFlush(aEpoch: Int64; const aProc: TmaxProc;
  out aEvents: TArray<TPendingEvent<t>>): Boolean;
var
  lDiscarded: TArray<TmaxProc>;
  lStep: TmaxQueuedStep;
begin
  lStep := Default(TmaxQueuedStep);
  TMonitor.Enter(Self);
  try
    if not TakePendingLocked(aEpoch, aEvents) then
      Exit(False);
    fFlushScheduled := True;
    if AdmitQueuedItemLocked(lDiscarded, @fCoalesceEpoch) then
      EnqueueAdmittedLocked(aProc, lStep);
    if aEpoch <> fCoalesceEpoch then
      Exit(False);
    // Posts may have arrived while admission was waiting.
    Result := fPending.Count > 0;
    fFlushScheduled := Result;
  finally
    TMonitor.Exit(Self);
  end;
  FinishDetachedStep(lStep);
end;

destructor TTypedTopic<t>.Destroy;
begin
  fDeferredBatches.Free;
  fPending.Free;
  fSelecting.Free;
  inherited Destroy;
end;

{ TNamedTopic }

function TNamedTopic.Add(const aHandler: TmaxProc; aMode: TmaxDelivery; out aState: ImaxSubscriptionState;
  const aMailbox: ImaxMailbox = nil; const aMailboxInternal: ImaxBusMailbox = nil): TmaxSubscriptionToken;
var
  lSub: TNamedSubscriber;
begin
  TMonitor.Enter(Self);
  try
    lSub := PrepareSubscriber(aHandler, aMode, aMailbox, aMailboxInternal, nil);
    PublishLocked(lSub);
    aState := lSub.State;
    Result := lSub.Token;
  finally
    TMonitor.Exit(Self);
  end;
end;

function TNamedTopic.PrepareSubscriber(const aHandler: TmaxProc; aMode: TmaxDelivery; const aMailbox: ImaxMailbox;
  const aMailboxInternal: ImaxBusMailbox; aTarget: TObject): TNamedSubscriber;
begin
  Result.Handler := aHandler;
  Result.Mailbox := aMailbox;
  Result.MailboxInternal := aMailboxInternal;
  Result.Mode := aMode;
  Result.Target := TmaxWeakTarget.Create(aTarget);
  Result.StateObj := TmaxSubscriptionState.Create;
  Result.State := Result.StateObj;
  TMonitor.Enter(Self);
  try
    if fNextToken = 0 then
      fNextToken := 1;
    Result.Token := fNextToken;
    Inc(fNextToken);
  finally
    TMonitor.Exit(Self);
  end;
end;

procedure TNamedTopic.PublishLocked(const aSubscriber: TNamedSubscriber);
begin
  PruneDeadLocked;
  fSubs := fSubs + [aSubscriber];
end;

procedure TNamedTopic.RemoveByToken(aToken: TmaxSubscriptionToken);
var
  lCount, lIdx, lOut: integer;
  lNew, lPrevious: TArray<TNamedSubscriber>;
begin
  TMonitor.Enter(Self);
  try
    // A handler or mailbox can run cleanup code when the old list is released.
    lPrevious := fSubs;
    PruneDeadLocked;
    lCount := length(fSubs);
    if lCount = 0 then
      exit;
    lNew := nil;
    SetLength(lNew, lCount);
    lOut := 0;
    for lIdx := 0 to lCount - 1 do
      if fSubs[lIdx].Token <> aToken then
      begin
        lNew[lOut] := fSubs[lIdx];
        Inc(lOut);
      end
      else if assigned(fSubs[lIdx].State) then
        fSubs[lIdx].State.Deactivate;
    if lOut = lCount then
    begin
      SetLength(lNew, 0);
      exit;
    end;
    SetLength(lNew, lOut);
    fSubs := lNew;
  finally
    TMonitor.Exit(Self);
    lPrevious := nil;
  end;
end;

procedure TNamedTopic.PruneDeadLocked;
var
  lNeedsPrune: boolean;
  lIdx, lCount, lOut: integer;
  lCopy: TArray<TNamedSubscriber>;
  lKeep: boolean;
begin
  lCount := length(fSubs);
  if lCount = 0 then
    exit;
  lNeedsPrune := False;
  for lIdx := 0 to lCount - 1 do
    if (not fSubs[lIdx].Target.IsAlive) or
      (assigned(fSubs[lIdx].State) and not fSubs[lIdx].State.IsActive) then
    begin
      lNeedsPrune := True;
      break;
    end;
  if not lNeedsPrune then
    exit;
  SetLength(lCopy, lCount);
  lOut := 0;
  for lIdx := 0 to lCount - 1 do
  begin
    lKeep := fSubs[lIdx].Target.IsAlive;
    if lKeep and assigned(fSubs[lIdx].State) then
      lKeep := fSubs[lIdx].State.IsActive;
    if lKeep then
    begin
      lCopy[lOut] := fSubs[lIdx];
      Inc(lOut);
    end
    else if assigned(fSubs[lIdx].State) then
      fSubs[lIdx].State.Deactivate;
  end;
  SetLength(lCopy, lOut);
  fSubs := lCopy;
end;

function TNamedTopic.Snapshot: TArray<TNamedSubscriber>;
begin
  TMonitor.Enter(Self);
  try
    Result := fSubs;
  finally
    TMonitor.Exit(Self);
  end;
end;

procedure TNamedTopic.RemoveByTarget(const aTarget: TObject);
var
  lCount, lIdx, lOut: integer;
  lNew, lPrevious: TArray<TNamedSubscriber>;
begin
  if aTarget = nil then
    exit;
  TMonitor.Enter(Self);
  try
    // A handler or mailbox can run cleanup code when the old list is released.
    lPrevious := fSubs;
    PruneDeadLocked;
    lCount := length(fSubs);
    if lCount = 0 then
      exit;
    lNew := nil;
    SetLength(lNew, lCount);
    lOut := 0;
    for lIdx := 0 to lCount - 1 do
      if not fSubs[lIdx].Target.Matches(aTarget) then
      begin
        lNew[lOut] := fSubs[lIdx];
        Inc(lOut);
      end
      else if assigned(fSubs[lIdx].State) then
        fSubs[lIdx].State.Deactivate;
    if lOut <> lCount then
    begin
      SetLength(lNew, lOut);
      fSubs := lNew;
    end;
  finally
    TMonitor.Exit(Self);
    lPrevious := nil;
  end;
end;

procedure TNamedTopic.SetSticky(aEnable: boolean);
begin
  TMonitor.Enter(Self);
  try
    inherited SetSticky(aEnable);
    if not aEnable then
      fHasLast := False;
  finally
    TMonitor.Exit(Self);
  end;
end;

procedure TNamedTopic.ResetTopic;
var
  lDiscarded: TmaxProcQueue;
  lIdx: Integer;
  lRemoved: TArray<TNamedSubscriber>;
begin
  TMonitor.Enter(Self);
  try
    ResetLocked(lDiscarded);
    lRemoved := fSubs;
    for lIdx := 0 to High(fSubs) do
      if assigned(fSubs[lIdx].State) then
        fSubs[lIdx].State.Deactivate;
    fSubs := nil;
    fHasLast := False;
  finally
    TMonitor.Exit(Self);
  end;
  lDiscarded.Free;
  lRemoved := nil;
end;

// One step, so a new subscriber gets the signal either from the list or as a replay.
function TNamedTopic.CacheAndSnapshot: TArray<TNamedSubscriber>;
begin
  TMonitor.Enter(Self);
  try
    if fSticky then
      fHasLast := True;
    Result := Snapshot;
  finally
    TMonitor.Exit(Self);
  end;
end;

function TNamedTopic.HasCached: boolean;
begin
  TMonitor.Enter(Self);
  try
    Result := fSticky and fHasLast;
  finally
    TMonitor.Exit(Self);
  end;
end;

{ TmaxSubscriptionBase }

constructor TmaxSubscriptionBase.Create(const aState: ImaxSubscriptionState);
begin
  inherited Create;
  fState := aState;
end;

destructor TmaxSubscriptionBase.Destroy;
begin
  Unsubscribe;
  inherited Destroy;
end;

procedure TmaxSubscriptionBase.Unsubscribe;
var
  lPin: ImaxBus;
begin
  if fState = nil then
    Exit;
  fState.Deactivate;
  if TInterlocked.Exchange(fDetached, 1) <> 0 then
    Exit;
  if (fLifetime <> nil) and not fLifetime.TryEnter(lPin) then
    Exit;
  try
    Detach;
  finally
    if fLifetime <> nil then
      fLifetime.Leave(lPin);
  end;
end;

function TmaxSubscriptionBase.WaitAndUnsubscribe(aTimeoutMs: Cardinal): Boolean;
begin
  Unsubscribe;
  Result := fState.WaitForIdle(aTimeoutMs);
end;

function TmaxSubscriptionBase.IsActive: boolean;
begin
  Result := fState.IsActive and ((fLifetime = nil) or fLifetime.Attached);
end;

{ TmaxTypedSubscription<T> }

constructor TmaxTypedSubscription<t>.Create(aTopic: TTypedTopic<t>; aToken: TmaxSubscriptionToken; const aState: ImaxSubscriptionState);
begin
  inherited Create(aState);
  fLifetime := aTopic.fLifetime;
  fTopic := aTopic;
  fToken := aToken;
end;

procedure TmaxTypedSubscription<t>.Detach;
begin
  fTopic.RemoveByToken(fToken);
end;

{ TmaxNamedSubscription }

constructor TmaxNamedSubscription.Create(aTopic: TNamedTopic; aToken: TmaxSubscriptionToken; const aState: ImaxSubscriptionState);
begin
  inherited Create(aState);
  fLifetime := aTopic.fLifetime;
  fTopic := aTopic;
  fToken := aToken;
end;

procedure TmaxNamedSubscription.Detach;
begin
  fTopic.RemoveByToken(fToken);
end;

{ TmaxNamedWildcardSubscription }

constructor TmaxNamedWildcardSubscription.Create(const aBus: TmaxBus; aToken: TmaxSubscriptionToken;
  const aState: ImaxSubscriptionState);
begin
  inherited Create(aState);
  fLifetime := aBus.fLifetime;
  fBus := aBus;
  fToken := aToken;
end;

procedure TmaxNamedWildcardSubscription.Detach;
begin
  fBus.RemoveNamedWildcardByToken(fToken);
end;

{ TmaxAutoBridgeSubscription }

constructor TmaxAutoBridgeSubscription.Create(const aBus: TmaxBus; aToken: TmaxSubscriptionToken;
  const aState: ImaxSubscriptionState);
begin
  inherited Create(aState);
  fLifetime := aBus.fLifetime;
  fBus := aBus;
  fToken := aToken;
end;

procedure TmaxAutoBridgeSubscription.Detach;
begin
  fBus.RemoveAutoBridgeByToken(fToken);
end;

{ TmaxDelayedPostHandle }

constructor TmaxDelayedPostHandle.Create(const aBus: TmaxBus; aEpoch: Int64);
begin
  inherited Create;
  fBus := aBus;
  fLifetime := aBus.fLifetime;
  fEpoch := aEpoch;
  fState := 0;
end;

procedure TmaxDelayedPostHandle.SyncEpoch;
var
  lPin: ImaxBus;
begin
  if not fLifetime.TryEnter(lPin) then
  begin
    TInterlocked.CompareExchange(fState, 1, 0);
    Exit;
  end;
  try
    if TInterlocked.CompareExchange(fBus.fDelayedPostEpoch, 0, 0) <> fEpoch then
      TInterlocked.CompareExchange(fState, 1, 0);
  finally
    fLifetime.Leave(lPin);
  end;
end;

function TmaxDelayedPostHandle.Cancel: boolean;
begin
  SyncEpoch;
  Result := TInterlocked.CompareExchange(fState, 1, 0) = 0;
end;

function TmaxDelayedPostHandle.IsPending: boolean;
begin
  SyncEpoch;
  Result := TInterlocked.CompareExchange(fState, 0, 0) = 0;
end;

function DefaultAsync: IEventNexusScheduler;
begin
  TMonitor.Enter(gAsyncLock);
  try
    if gAsyncScheduler <> nil then
      Exit(gAsyncScheduler);
    if gAsyncFallback = nil then
      gAsyncFallback := CreateMaxAsyncScheduler;
    Result := gAsyncFallback;
  finally
    TMonitor.Exit(gAsyncLock);
  end;
end;

function maxBus: ImaxBus;
begin
  if gBus = nil then
  begin
    TMonitor.Enter(gBusLock);
    try
      if gBus = nil then
        gBus := TmaxBus.Create(DefaultAsync);
    finally
      TMonitor.Exit(gBusLock);
    end;
  end;
  Result := gBus;
end;

procedure maxSetAsyncErrorHandler(const aHandler: TOnAsyncError);
var
  lPrevious: TOnAsyncError;
begin
  gHookLock.BeginWrite;
  try
    lPrevious := gAsyncError;
    gAsyncError := aHandler;
  finally
    gHookLock.EndWrite;
  end;
  lPrevious := nil;
end;

procedure maxSetDispatchTrace(const aHandler: TOnDispatchTrace);
var
  lPrevious: TOnDispatchTrace;
begin
  gHookLock.BeginWrite;
  try
    lPrevious := gDispatchTrace;
    gDispatchTrace := aHandler;
  finally
    gHookLock.EndWrite;
  end;
  lPrevious := nil;
end;

procedure maxSetMetricCallback(const aSampler: TOnMetricSample);
var
  lPrevious: TOnMetricSample;
begin
  gHookLock.BeginWrite;
  try
    lPrevious := gMetricSample;
    gMetricSample := aSampler;
    TmaxTopicBase.fSamplingEnabled := Assigned(aSampler);
  finally
    gHookLock.EndWrite;
  end;
  lPrevious := nil;
end;

procedure maxSetMetricSampleInterval(aIntervalMs: Cardinal);
var
  lTicks: UInt64;
begin
  lTicks := (UInt64(aIntervalMs) * UInt64(TMaxStopwatch.Frequency)) div 1000;
  if (aIntervalMs <> 0) and (lTicks = 0) then
    lTicks := 1;
  gHookLock.BeginWrite;
  try
    gMetricSampleIntervalTicks := lTicks;
  finally
    gHookLock.EndWrite;
  end;
end;

procedure maxSetQueuePresetNamed(const aName: string; aPreset: TmaxQueuePreset);
var
  lBusImpl: ImaxBusImpl;
  lBus: ImaxBus;
  lNameKey: TmaxString;
begin
  lBus := maxBus;
  if not Supports(lBus, ImaxBusImpl, lBusImpl) then
    raise Exception.Create(SInvalidBusImplementation);
  lNameKey := aName;
  TmaxBus(lBusImpl.GetSelf).SetQueuePresetNamed(lNameKey, aPreset);
end;

procedure maxSetQueuePresetForType(const aType: PTypeInfo; aPreset: TmaxQueuePreset);
var
  lBusImpl: ImaxBusImpl;
  lBus: ImaxBus;
begin
  lBus := maxBus;
  if not Supports(lBus, ImaxBusImpl, lBusImpl) then
    raise Exception.Create(SInvalidBusImplementation);
  TmaxBus(lBusImpl.GetSelf).SetQueuePresetForType(aType, aPreset);
end;

procedure maxSetQueuePresetGuid(const aGuid: TGuid; aPreset: TmaxQueuePreset);
var
  lBusImpl: ImaxBusImpl;
  lBus: ImaxBus;
begin
  lBus := maxBus;
  if not Supports(lBus, ImaxBusImpl, lBusImpl) then
    raise Exception.Create(SInvalidBusImplementation);
  TmaxBus(lBusImpl.GetSelf).SetQueuePresetGuid(aGuid, aPreset);
end;

procedure maxSetAsyncScheduler(const aScheduler: IEventNexusScheduler);
var
  lBusImpl: ImaxBusImpl;
  lAsync, lPrevious: IEventNexusScheduler;
begin
  TMonitor.Enter(gBusLock);
  try
    TMonitor.Enter(gAsyncLock);
    try
      lPrevious := gAsyncScheduler;
      gAsyncScheduler := aScheduler;
      if gAsyncScheduler <> nil then
        lAsync := gAsyncScheduler
      else
      begin
        if gAsyncFallback = nil then
          gAsyncFallback := CreateMaxAsyncScheduler;
        lAsync := gAsyncFallback;
      end;
    finally
      TMonitor.Exit(gAsyncLock);
    end;
    if gBus <> nil then
    begin
      if not Supports(gBus, ImaxBusImpl, lBusImpl) then
        raise Exception.Create(SInvalidBusImplementation);
      TmaxBus(lBusImpl.GetSelf).SetAsyncScheduler(lAsync);
    end;
  finally
    TMonitor.Exit(gBusLock);
  end;
  lPrevious := nil;
end;

function maxGetAsyncScheduler: IEventNexusScheduler;
begin
  Result := DefaultAsync;
end;

procedure maxSetMainThreadPolicy(aPolicy: TmaxMainThreadPolicy);
begin
  gMainThreadPolicy := aPolicy;
end;

{ TMailboxTypedDispatchItem<T> }

constructor TMailboxTypedDispatchItem<T>.Create(const aOwner: TObject; aGeneration: Int64;
  const aTopic: TTypedTopic<T>; const aHandler: TmaxProcOf<T>; const aValue: T; aToken: TmaxSubscriptionToken;
  const aState: ImaxSubscriptionState);
begin
  inherited Create;
  fGeneration := aGeneration;
  fHandler := aHandler;
  fOwner := aOwner;
  fLifetime := aTopic.fLifetime;
  fState := aState;
  fToken := aToken;
  fTopic := aTopic;
  fValue := aValue;
end;

function TMailboxTypedDispatchItem<T>.CanEnqueue: Boolean;
begin
  Result := fState.IsActive;
end;

function TMailboxTypedDispatchItem<T>.ShouldPurge(const aOwner: TObject; aGeneration: Int64): Boolean;
begin
  Result := (fOwner = aOwner) and (fGeneration < aGeneration);
end;

function TMailboxTypedDispatchItem<T>.Invoke: Boolean;
var
  lEpoch: Integer;
  lPin: ImaxBus;
  lFrame: TmaxInvocation;
  lTrace: TmaxBus.TInvokeTrace;
begin
  Result := False;
  // A mailbox can outlive the bus and its topics.
  if (fLifetime <> nil) and not fLifetime.TryEnter(lPin) then
    Exit;
  try
    lEpoch := fTopic.Epoch;
    if not fState.TryEnter(lFrame) then
      Exit;
    try
      try
        lTrace.Start(fTopic.MetricName, Posting, fToken, -1);
        fHandler(fValue);
        lTrace.Finish;
        fTopic.AddDelivered(lEpoch, 1);
        Result := True;
      except
        on e: Exception do
        begin
          lTrace.Finish(e);
          fTopic.AddException(lEpoch);
          if (e is EAccessViolation) or (e is EInvalidPointer) then
          begin
            fTopic.RemoveByToken(fToken);
            Exit(False);
          end;
          raise;
        end;
      end;
    finally
      fState.Leave;
    end;
  finally
    if fLifetime <> nil then
      fLifetime.Leave(lPin);
  end;
end;

{ TMailboxNamedDispatchItem }

constructor TMailboxNamedDispatchItem.Create(const aOwner: TObject; aGeneration: Int64; const aTopic: TNamedTopic;
  const aHandler: TmaxProc; aToken: TmaxSubscriptionToken; const aState: ImaxSubscriptionState);
begin
  inherited Create;
  fGeneration := aGeneration;
  fHandler := aHandler;
  fOwner := aOwner;
  fLifetime := aTopic.fLifetime;
  fState := aState;
  fToken := aToken;
  fTopic := aTopic;
end;

function TMailboxNamedDispatchItem.CanEnqueue: Boolean;
begin
  Result := fState.IsActive;
end;

function TMailboxNamedDispatchItem.ShouldPurge(const aOwner: TObject; aGeneration: Int64): Boolean;
begin
  Result := (fOwner = aOwner) and (fGeneration < aGeneration);
end;

function TMailboxNamedDispatchItem.Invoke: Boolean;
var
  lEpoch: Integer;
  lPin: ImaxBus;
  lFrame: TmaxInvocation;
  lTrace: TmaxBus.TInvokeTrace;
begin
  Result := False;
  // A mailbox can outlive the bus and its topics.
  if (fLifetime <> nil) and not fLifetime.TryEnter(lPin) then
    Exit;
  try
    lEpoch := fTopic.Epoch;
    if not fState.TryEnter(lFrame) then
      Exit;
    try
      try
        lTrace.Start(fTopic.MetricName, Posting, fToken, -1);
        fHandler();
        lTrace.Finish;
        fTopic.AddDelivered(lEpoch, 1);
        Result := True;
      except
        on e: Exception do
        begin
          lTrace.Finish(e);
          fTopic.AddException(lEpoch);
          if (e is EAccessViolation) or (e is EInvalidPointer) then
          begin
            fTopic.RemoveByToken(fToken);
            Exit(False);
          end;
          raise;
        end;
      end;
    finally
      fState.Leave;
    end;
  finally
    if fLifetime <> nil then
      fLifetime.Leave(lPin);
  end;
end;

{ TDeferredBatchRunner<T> }

constructor TDeferredBatchRunner<T>.Create(const aBus: TmaxBus; const aTopicName: TmaxString;
  const aTopic: TTypedTopic<T>; const aItems: TArray<TDeferredDispatchItem<T>>; aRaiseMainThreadRequired: boolean);
begin
  inherited Create;
  fBus := aBus;
  fItems := aItems;
  fRaiseMainThreadRequired := aRaiseMainThreadRequired;
  fTopic := aTopic;
  fTopicName := aTopicName;
end;

function TDeferredBatchRunner<T>.CaptureError(aIndex: Integer; aError: Exception): Boolean;
var
  lDetail: TmaxDispatchErrorDetail;
begin
  lDetail := TmaxBus.DispatchErrorDetail(fTopicName, fItems[aIndex].Subscriber.Mode, fItems[aIndex].Subscriber.Token,
    TmaxDispatchSubscriberKind.Exact, fItems[aIndex].SubscriberIndex, aError);
  fRefused := (aError is EmaxMainThreadRequired) and fRaiseMainThreadRequired;
  Result := not fRefused or (fErrors <> nil);
  if Result then
    TmaxBus.AddDispatchError(lDetail, fErrors, fErrorDetails)
  else
    EmaxMainThreadRequired(aError).fDetail := lDetail;
end;

destructor TDeferredBatchRunner<T>.Destroy;
begin
  fErrors.Free;
  inherited;
end;

// A loop, because thousands of batches can wait behind a slow handler.
procedure TDeferredBatchRunner<T>.Advance;
var
  lNextBatch: IDeferredBatch;
begin
  while not fBus.fLifetime.Abandoned and fTopic.CompleteDeferredBatch(fEpoch, lNextBatch) do
    try
      if not lNextBatch.RunItems(0) then
        Exit;
    except
      on e: Exception do
        TmaxTopicBase.ReportAsyncError(fTopicName, e);
    end;
end;

procedure TDeferredBatchRunner<T>.RaiseErrors;
var
  lErrors: TmaxExceptionList;
begin
  if fErrors <> nil then
  begin
    lErrors := fErrors;
    fErrors := nil;
    raise EmaxDispatchError.Create(lErrors, fErrorDetails);
  end;
end;

procedure TDeferredBatchRunner<T>.RecordResult(aSuccess: Boolean);
begin
  TMonitor.Enter(fTopic);
  try
    if fEpoch <> fTopic.fDeferredEpoch then
      Exit;
    if aSuccess then
      TInterlocked.Increment(fTopic.fDeliveredTotal.Value)
    else
      TInterlocked.Increment(fTopic.fExceptionsTotal.Value);
  finally
    TMonitor.Exit(fTopic);
  end;
  fTopic.TouchMetrics;
end;

procedure TDeferredBatchRunner<T>.Invoke(aIndex: Integer);
var
  lSub: TTypedSubscriber<T>;
  lFrame: TmaxInvocation;
  lTrace: TmaxBus.TInvokeTrace;
begin
  lSub := fItems[aIndex].Subscriber;
  if not fBus.EnterTypedSubscriber<T>(fTopic, lSub, lFrame) then
    Exit;
  try
    try
      lTrace.Start(fTopicName, lSub.Mode, lSub.Token, fItems[aIndex].SubscriberIndex);
      lSub.Handler(fItems[aIndex].Value);
      lTrace.Finish;
      RecordResult(True);
    except
      on e: Exception do
      begin
        lTrace.Finish(e);
        RecordResult(False);
        if not (lSub.Target.AutoRemoveOnFault and ((e is EAccessViolation) or (e is EInvalidPointer))) then
          raise;
        fTopic.RemoveByToken(lSub.Token);
      end;
    end;
  finally
    lSub.State.Leave;
  end;
end;

// Skips subscribers that left and removes those whose target is gone.
function TDeferredBatchRunner<T>.NextLive(aIndex: Integer): Integer;
begin
  Result := aIndex;
  while Result <= High(fItems) do
  begin
    if fItems[Result].Subscriber.State.IsActive then
    begin
      if fItems[Result].Subscriber.Target.IsAlive then
        Break;
      fTopic.RemoveByToken(fItems[Result].Subscriber.Token);
    end;
    Inc(Result);
  end;
end;

procedure TDeferredBatchRunner<T>.Continue(aIndex: Integer);
var
  lComplete: Boolean;
begin
  try
    lComplete := RunSegment(aIndex, aIndex = 0);
  except
    // A refused Main delivery ends this batch only.
    Advance;
    raise;
  end;
  if lComplete then
    Advance;
  // Only the original caller owns the aggregate, even when it hands off mid-batch.
  if aIndex = 0 then
    RaiseErrors;
end;

function TDeferredBatchRunner<T>.RunItems(aIndex: Integer): Boolean;
begin
  // The poster of a batch that was waiting in the queue has already returned.
  Result := RunSegment(aIndex, False);
end;

function TDeferredBatchRunner<T>.RunSegment(aIndex: Integer; aPosting: Boolean): Boolean;
begin
  aIndex := NextLive(aIndex);
  while (aIndex <= High(fItems)) and not fRefused do
  begin
    if not aPosting and fBus.fLifetime.Abandoned then
      Break;
    if not RunItem(aIndex, aPosting) then
      Exit(False);
    aIndex := NextLive(aIndex + 1);
  end;
  Result := True;
end;

// False when the scheduled callback continues the batch.
function TDeferredBatchRunner<T>.RunItem(aIndex: Integer; aPosting: Boolean): Boolean;
var
  lRunner: IDeferredBatch;
  lDispatchState: Integer;
  lMode: TmaxDelivery;
begin
  // Only the last of submission and invocation to finish advances the batch.
  lRunner := Self;
  lMode := fItems[aIndex].Subscriber.Mode;
  lDispatchState := 0;
  try
    fBus.DispatchSubscriber(fTopicName, lMode,
      procedure
      begin
        try
          lRunner.Invoke(aIndex);
        except
          on e: Exception do
          begin
            if TInterlocked.Exchange(lDispatchState, 2) <> 1 then
              raise;
            // Report the scheduled failure before a later handler can mask it.
            TmaxTopicBase.ReportAsyncError(fTopicName, e);
            lRunner.Continue(aIndex + 1);
            Exit;
          end;
        end;
        if TInterlocked.Exchange(lDispatchState, 2) = 1 then
          lRunner.Continue(aIndex + 1);
      end, nil);
  except
    on e: Exception do
    begin
      if fReplay or not aPosting then
      begin
        // InvokeDelivery reports inline handler failures. Only a failed submission remains.
        if lDispatchState <> 2 then
        begin
          RecordResult(False);
          if (e is EmaxMainThreadRequired) and fRaiseMainThreadRequired then
            raise;
          TmaxTopicBase.ReportAsyncError(fTopicName, e);
        end;
        Exit(True);
      end;
      if not CaptureError(aIndex, e) then
        raise;
      Exit(True);
    end;
  end;
  Result := TInterlocked.CompareExchange(lDispatchState, 1, 0) = 2;
end;

function TmaxBus.NamedHandler(aTopic: TNamedTopic; aSub: TNamedSubscriber;
  aKind: TmaxDispatchSubscriberKind; aIndex: Integer): TmaxProc;
begin
  Result :=
    procedure
    begin
      InvokeNamedSubscriber(aTopic, aSub, aKind, aIndex);
    end;
end;

function MakeNamedAutoMethodProc(const aMethodPtr: TMethod): TmaxProc;
type
  TNoArgObjProc = procedure of object;
var
  lMethodPtr: TMethod;
begin
  lMethodPtr := aMethodPtr;
  Result :=
    procedure
    var
      lProc: TNoArgObjProc;
    begin
      TMethod(lProc) := lMethodPtr;
      lProc();
    end;
end;

function TmaxBus.AddAutoBridgeSubscription(aParam: TRttiParameter; aAttribute: maxSubscribeAttribute;
  const aMethodPtr: TMethod; aPending: TObjectList<TmaxAutoBridgeEntry>): ImaxSubscription;
var
  lState: ImaxSubscriptionState;
  lStateObj: TmaxSubscriptionState;
  lEntry: TmaxAutoBridgeEntry;
  lFamily: TmaxTopicFamily;
  lGuid: TGuid;
  lParamType: TRttiType;
begin
  lParamType := aParam.ParamType;
  lGuid := cGuidNull;
  if aAttribute.Name <> '' then
    lFamily := tfNamed
  else if (lParamType is TRttiInterfaceType) and not IsEqualGUID(TRttiInterfaceType(lParamType).GUID, cGuidNull) then
  begin
    lGuid := TRttiInterfaceType(lParamType).GUID;
    lFamily := tfGuid;
  end else
    lFamily := tfTyped;
  lStateObj := TmaxSubscriptionState.Create;
  lState := lStateObj;
  TMonitor.Enter(fAutoBridgeLock);
  try
    lEntry := TmaxAutoBridgeEntry.Create(lFamily, fAutoBridgeNextToken, lParamType.Handle, aAttribute.Name, lGuid,
      aMethodPtr, aAttribute.Delivery, lState, lStateObj, TObject(aMethodPtr.Data));
    Inc(fAutoBridgeNextToken);
  finally
    TMonitor.Exit(fAutoBridgeLock);
  end;
  lEntry.ParamFlags := aParam.Flags;
  aPending.Add(lEntry);
  Result := TmaxAutoBridgeSubscription.Create(Self, lEntry.Token, lState);
end;

// Other threads see all payload methods of an object at once. A handler can then leave the bus with every one of them.
procedure TmaxBus.PublishAttributed(aPending: TObjectList<TmaxAutoBridgeEntry>);
begin
  if aPending.Count = 0 then
    Exit;
  TMonitor.Enter(fAutoBridgeLock);
  try
    while aPending.Count > 0 do
      if aPending[0].StateObj.IsActive then
      begin
        fAutoBridgeSubs.Add(aPending.ExtractAt(0));
        TInterlocked.Increment(fAutoBridgeCount);
      end else
        // A signal replay already called AutoUnsubscribe.
        aPending.Delete(0);
    TInterlocked.Increment(fAutoBridgeVersion);
  finally
    TMonitor.Exit(fAutoBridgeLock);
  end;
end;

procedure TmaxBus.RemoveAutoBridgeByToken(aToken: TmaxSubscriptionToken);
var
  lIdx: integer;
  lEntry: TmaxAutoBridgeEntry;
begin
  TMonitor.Enter(fAutoBridgeLock);
  try
    for lIdx := fAutoBridgeSubs.Count - 1 downto 0 do
      if fAutoBridgeSubs[lIdx].Token = aToken then
      begin
        lEntry := fAutoBridgeSubs[lIdx];
        if Assigned(lEntry.StateObj) then
          lEntry.StateObj.Deactivate
        else if Assigned(lEntry.State) then
          lEntry.State.Deactivate;
        fAutoBridgeSubs.Delete(lIdx);
        TInterlocked.Decrement(fAutoBridgeCount);
        TInterlocked.Increment(fAutoBridgeVersion);
        Break;
      end;
  finally
    TMonitor.Exit(fAutoBridgeLock);
  end;
end;

function TmaxBus.MatchAttributed(aFamily: TmaxTopicFamily; aKey: PTypeInfo; const aName: TmaxString;
  const aGuid: TGuid; out aVersion: Integer): TArray<TmaxAutoBridgeSnapshot>;
var
  i, lCount: Integer;
  lEntry: TmaxAutoBridgeEntry;
  lMatches: Boolean;
begin
  Result := nil;
  aVersion := fAutoBridgeVersion;
  if fAutoBridgeCount = 0 then
    Exit;
  TMonitor.Enter(fAutoBridgeLock);
  try
    aVersion := fAutoBridgeVersion;
    lCount := 0;
    i := 0;
    while i < fAutoBridgeSubs.Count do
    begin
      lEntry := fAutoBridgeSubs[i];
      if not lEntry.Target.IsAlive then
      begin
        // Someone freed the receiver without AutoUnsubscribe. Its topic drops it at the next delivery.
        lEntry.StateObj.Deactivate;
        fAutoBridgeSubs.Delete(i);
        TInterlocked.Decrement(fAutoBridgeCount);
        Continue;
      end;
      Inc(i);
      if lEntry.Family <> aFamily then
        Continue;
      if aFamily = tfGuid then
        lMatches := IsEqualGUID(lEntry.GuidKey, aGuid)
      else
        lMatches := (lEntry.ParamType = aKey) and ((aFamily = tfTyped) or NameEquals(lEntry.NameKey, aName));
      if not lMatches or not lEntry.StateObj.IsActive then
        Continue;
      SetLength(Result, lCount + 1);
      Result[lCount].MethodPtr := lEntry.MethodPtr;
      Result[lCount].ParamFlags := lEntry.ParamFlags;
      Result[lCount].Mode := lEntry.Mode;
      Result[lCount].State := lEntry.State;
      Result[lCount].StateObj := lEntry.StateObj;
      Result[lCount].Target := lEntry.Target;
      Inc(lCount);
    end;
  finally
    TMonitor.Exit(fAutoBridgeLock);
  end;
end;

function TmaxBus.HasAttributed(aFamily: TmaxTopicFamily; aKey: PTypeInfo; const aName: TmaxString;
  const aGuid: TGuid): Boolean;
var
  lVersion: Integer;
begin
  Result := MatchAttributed(aFamily, aKey, aName, aGuid, lVersion) <> nil;
end;

// AutoSubscribe only knows its parameter types at run time, so the first later post brings the topic up to date.
// Whoever does it also replays the retained event, in the same step. So a new method gets each event once.
procedure TmaxBus.SyncAttributed<t>(aTopic: TTypedTopic<t>);
var
  lEntries: TArray<TmaxAutoBridgeSnapshot>;
  lGuid: TGuid;
  lVersion: Integer;
begin
  if (aTopic = nil) or (aTopic.fAttributedVersion = fAutoBridgeVersion) then
    Exit;
  lGuid := TGUID.Empty;
  if aTopic.fFamily = tfGuid then
    lGuid := GuidForType(TypeInfo(t));
  lEntries := MatchAttributed(aTopic.fFamily, TypeInfo(t), aTopic.fNameKey, lGuid, lVersion);
  AdoptAttributed<t>(aTopic, lEntries, lVersion);
end;

procedure TmaxBus.AdoptAttributed<t>(aTopic: TTypedTopic<t>; const aEntries: TArray<TmaxAutoBridgeSnapshot>;
  aVersion: Integer);
var
  lJoined: TArray<TTypedSubscriber<t>>;
  lReplay: TPendingReplay;
begin
  TMonitor.Enter(aTopic);
  try
    lJoined := aTopic.AdoptAttributedLocked(aEntries, aVersion);
    ReplayLocked<t>(aTopic, aTopic.fMetricName, lJoined, False, lReplay);
  finally
    TMonitor.Exit(aTopic);
  end;
  FinishReplay(aTopic, lReplay);
end;

function TmaxBus.FindTopic(const aSettings: TTopicSettings): TmaxTopicBase;
var
  lTypes: TmaxTypeTopicDict;
begin
  Result := nil;
  case aSettings.Family of
    tfTyped:
      begin
        TMonitor.Enter(fTypedLock);
        try
          fTyped.TryGetValue(aSettings.Key, Result);
        finally
          TMonitor.Exit(fTypedLock);
        end;
      end;
    tfGuid:
      begin
        TMonitor.Enter(fGuidLock);
        try
          fGuid.TryGetValue(aSettings.Guid, Result);
        finally
          TMonitor.Exit(fGuidLock);
        end;
      end;
    tfNamed:
      begin
        TMonitor.Enter(fNamedTypedLock);
        try
          if fNamedTyped.TryGetValue(aSettings.Name, lTypes) then
            lTypes.TryGetValue(aSettings.Key, Result);
        finally
          TMonitor.Exit(fNamedTypedLock);
        end;
      end;
  end;
end;

// Runs after every method is registered, because a replay may call AutoUnsubscribe or free the receiver.
procedure TmaxBus.ReplayToInstance(aInstance: TObject);
var
  i: Integer;
  lKey: TTopicSettings;
  lKeys: TArray<TTopicSettings>;
  lTopic: TmaxTopicBase;
begin
  TMonitor.Enter(fAutoBridgeLock);
  try
    for i := 0 to fAutoBridgeSubs.Count - 1 do
      if fAutoBridgeSubs[i].MethodPtr.Data = Pointer(aInstance) then
      begin
        lKey := Default(TTopicSettings);
        lKey.Family := fAutoBridgeSubs[i].Family;
        lKey.Key := fAutoBridgeSubs[i].ParamType;
        lKey.Name := fAutoBridgeSubs[i].NameKey;
        lKey.Guid := fAutoBridgeSubs[i].GuidKey;
        lKeys := lKeys + [lKey];
      end;
  finally
    TMonitor.Exit(fAutoBridgeLock);
  end;
  for lKey in lKeys do
  begin
    lTopic := FindTopic(lKey);
    if lTopic <> nil then
      lTopic.ReplayToAttributed(Self);
  end;
end;

procedure TmaxBus.DescribeAutoBridgeDispatch(const aSnapshots: TArray<TmaxAutoBridgeSnapshot>;
  out aHasInline, aHasDeferred: boolean);
var
  lIdx: integer;
  lStateObj: TmaxSubscriptionState;
begin
  aHasInline := False;
  aHasDeferred := False;
  for lIdx := 0 to High(aSnapshots) do
  begin
    lStateObj := aSnapshots[lIdx].StateObj;
    if (lStateObj <> nil) and (not lStateObj.IsActive) then
      Continue;
    if not aSnapshots[lIdx].Target.IsAlive then
      Continue;
    if DeliveryRunsInline(aSnapshots[lIdx].Mode) then
      aHasInline := True
    else
      aHasDeferred := True;
  end;
end;

// True when Main delivery from this thread raises EmaxMainThreadRequired.
function TmaxBus.MainThreadRefused: Boolean;
begin
  Result := IsConsole and (gMainThreadPolicy = TmaxMainThreadPolicy.Strict) and
    (TThread.CurrentThread.ThreadID <> fMainThreadId) and not Scheduler.IsMainThread;
end;

function TmaxBus.DeliveryRunsInline(aDelivery: TmaxDelivery): boolean;
begin
  case aDelivery of
    Posting:
      Result := True;
    Async, Parallel:
      Result := False;
    Main:
      begin
        if (TThread.CurrentThread.ThreadID = fMainThreadId) or Scheduler.IsMainThread() then
          Exit(True);
        if not IsConsole then
          Exit(False);
        Result := gMainThreadPolicy = TmaxMainThreadPolicy.DegradeToPosting;
      end;
    Background:
      Result := (TThread.CurrentThread.ThreadID <> fMainThreadId) and (not Scheduler.IsMainThread());
  else
    Result := False;
  end;
end;

class function TmaxBus.HasLiveTypedSubscribers<t>(const aTopic: TTypedTopic<t>): boolean;
var
  lIdx: integer;
  lSnapshot: TArray<TTypedSubscriber<t>>;
  lStateObj: TmaxSubscriptionState;
begin
  Result := False;
  if aTopic = nil then
    Exit;
  lSnapshot := aTopic.Snapshot;
  for lIdx := 0 to High(lSnapshot) do
  begin
    lStateObj := lSnapshot[lIdx].StateObj;
    if lSnapshot[lIdx].Attributed or ((lStateObj <> nil) and (not lStateObj.IsActive)) then
      Continue;
    if not lSnapshot[lIdx].Target.IsAlive then
      Continue;
    Exit(True);
  end;
end;

function TmaxBus.EnterTypedSubscriber<t>(const aTopic: TTypedTopic<t>; const aSub: TTypedSubscriber<t>; out aFrame: TmaxInvocation): Boolean;
begin
  if (aSub.StateObj <> nil) and not aSub.StateObj.TryEnter(aFrame) then
    Exit(False);
  Result := aSub.Target.IsAlive;
  if not Result then
  begin
    aTopic.RemoveByToken(aSub.Token);
    if aSub.StateObj <> nil then
      aSub.StateObj.Leave;
  end;
end;

class procedure TmaxBus.InvokeTraced<t>(const aTopicName: TmaxString; aMode: TmaxDelivery;
  aToken: TmaxSubscriptionToken; const aHandler: TmaxProcOf<t>; const aValue: t; aIndex: Integer);
var
  lTrace: TInvokeTrace;
begin
  lTrace.Start(aTopicName, aMode, aToken, aIndex);
  try
    aHandler(aValue);
    lTrace.Finish;
  except
    on e: Exception do
    begin
      lTrace.Finish(e);
      raise;
    end;
  end;
end;

class procedure TmaxBus.RecordPostingFault<t>(const aTopicName: TmaxString; aTopic: TTypedTopic<t>;
  const aSub: TTypedSubscriber<t>; aIndex: Integer; aError: Exception; aRaiseMainThreadRequired: Boolean;
  aEpoch: Integer; var aFailure: EmaxDispatchError);
begin
  aTopic.AddException(aEpoch);
  if aSub.Target.AutoRemoveOnFault and ((aError is EAccessViolation) or (aError is EInvalidPointer)) then
    aTopic.RemoveByToken(aSub.Token)
  else if aRaiseMainThreadRequired and (aError is EmaxMainThreadRequired) and (aFailure = nil) then
    EmaxMainThreadRequired(aError).fDetail := DispatchErrorDetail(aTopicName, Posting, aSub.Token,
      TmaxDispatchSubscriberKind.Exact, aIndex, aError)
  else
    AddDispatchError(DispatchErrorDetail(aTopicName, Posting, aSub.Token, TmaxDispatchSubscriberKind.Exact, aIndex,
      aError), aFailure);
end;

function TmaxBus.InvokePosting<t>(const aTopicName: TmaxString; aTopic: TTypedTopic<t>;
  const aSubs: TArray<TTypedSubscriber<t>>; const aValue: t; aRaiseMainThreadRequired: Boolean;
  var aFailure: EmaxDispatchError): Integer;
var
  i, lCount: Integer;
  lFrame: TmaxInvocation;
  lStack: PPmaxInvocation;
  lState: TmaxSubscriptionState;
begin
  Result := 0;
  i := 0;
  lCount := Length(aSubs);
  // One stack frame serves every subscriber in turn. Threadvar access is too costly to repeat.
  lStack := TmaxSubscriptionState.InvocationStack;
  lFrame.Previous := lStack^;
  lFrame.fPostingTopic := aTopic;
  lFrame.fPostingEpoch := aTopic.Epoch;
  while i < lCount do
  begin
    try
      while i < lCount do
      begin
        lState := aSubs[i].StateObj;
        if (aSubs[i].Mode = Posting) and (aSubs[i].MailboxInternal = nil) and lState.TryAdmit then
        begin
          lFrame.State := lState;
          lStack^ := @lFrame;
          if aSubs[i].Target.IsAlive then
          begin
            if Assigned(gDispatchTrace) then
              InvokeTraced<t>(aTopicName, aSubs[i].Mode, aSubs[i].Token, aSubs[i].Handler, aValue, i)
            else
              aSubs[i].Handler(aValue);
            Inc(Result);
          end else
            aTopic.RemoveByToken(aSubs[i].Token);
          lStack^ := lFrame.Previous;
          lState.Retire;
        end;
        Inc(i);
      end;
    except
      on e: Exception do
      begin
        RecordPostingFault<t>(aTopicName, aTopic, aSubs[i], i, e, aRaiseMainThreadRequired, lFrame.fPostingEpoch, aFailure);
        aSubs[i].StateObj.Leave;
        if aRaiseMainThreadRequired and (e is EmaxMainThreadRequired) then
        begin
          if Result > 0 then
            aTopic.AddDelivered(lFrame.fPostingEpoch, Result);
          if aFailure <> nil then
            raise aFailure;
          raise;
        end;
        Inc(i);
      end;
    end;
  end;
end;

// True when strict main-thread policy refused the post. An earlier batch can delay that decision past this call.
function TmaxBus.StartDeferredBatch<t>(const aTopicName: TmaxString; const aTopic: TTypedTopic<t>;
      const aItems: TArray<TDeferredDispatchItem<t>>; var aDispatch: TTypedDispatch): Boolean;
var
  lBatch: TDeferredBatchRunner<t>;
  lRunner: IDeferredBatch;
begin
  lBatch := TDeferredBatchRunner<t>.Create(Self, aTopicName, aTopic, aItems, aDispatch.RaiseMainThreadRequired);
  lRunner := lBatch;
  Result := False;
  if not aTopic.EnqueueDeferredBatch(lRunner, lBatch.fEpoch) then
    Exit;
  try
    lRunner.Continue(0);
  except
    on e: EmaxDispatchError do
    begin
      Result := lBatch.fRefused;
      MergeDispatchError(e, aDispatch.Errors, aDispatch.Details);
    end;
    on e: EmaxMainThreadRequired do
    begin
      if aDispatch.Errors = nil then
        raise;
      Result := True;
      AddDispatchError(e.fDetail, aDispatch.Errors, aDispatch.Details);
    end;
    on e: Exception do
      AddDispatchError(DispatchErrorDetail(aTopicName, Main, 0, TmaxDispatchSubscriberKind.Unknown, -1, e),
        aDispatch.Errors, aDispatch.Details);
  end;
end;

class function TmaxBus.DeferredItems<t>(const aSubs: TArray<TTypedSubscriber<t>>; const aValue: t;
  aLimit: Integer): TArray<TDeferredDispatchItem<t>>;
var
  i, lCount: Integer;
begin
  SetLength(Result, aLimit);
  lCount := 0;
  for i := 0 to High(aSubs) do
    if (aSubs[i].MailboxInternal = nil) and (aSubs[i].Mode in [Main, Background]) and (lCount < aLimit) and
      aSubs[i].State.IsActive then
    begin
      Result[lCount].Subscriber := aSubs[i];
      Result[lCount].Value := aValue;
      Result[lCount].SubscriberIndex := i;
      Inc(lCount);
    end;
  SetLength(Result, lCount);
end;

procedure TmaxBus.CollectDeferred<t>(const aTopicName: TmaxString; const aTopic: TTypedTopic<t>;
      const aSubs: TArray<TTypedSubscriber<t>>; const aValue: t; var aDispatch: TTypedDispatch);
var
  i, lCount, lLanes: Integer;
  lRefused: Boolean;
begin
  lCount := 0;
  lLanes := 0;
  lRefused := False;
  for i := 0 to High(aSubs) do
  begin
    if aSubs[i].MailboxInternal <> nil then
    begin
      if not aSubs[i].Target.IsAlive then
        aTopic.RemoveByToken(aSubs[i].Token)
      else
        try
          if TryPostMailboxTypedDispatchItem<t>(aTopic, aSubs[i], aValue, aDispatch.MailboxRejected) then
            aDispatch.MailboxAccepted := True;
        except
          on e: Exception do
          begin
            aTopic.AddException(aTopic.Epoch);
            AddDispatchError(DispatchErrorDetail(aTopicName, Posting, aSubs[i].Token, TmaxDispatchSubscriberKind.Exact,
              i, e), aDispatch.Errors, aDispatch.Details);
          end;
        end;
      Continue;
    end;
    if (aSubs[i].Mode = Posting) or not aSubs[i].State.IsActive then
      Continue;
    if not aSubs[i].Target.IsAlive then
    begin
      aTopic.RemoveByToken(aSubs[i].Token);
      Continue;
    end;
    if aSubs[i].Lane <> nil then
      Inc(lLanes)
    else
      Inc(lCount);
    lRefused := lRefused or ((aSubs[i].Mode = Main) and MainThreadRefused);
  end;
  aDispatch.DeferredAccepted := (lLanes <> 0) or (lCount <> 0);
  // A slow inline handler must not delay the lanes, but a refused post must not reach them.
  lRefused := lRefused and aDispatch.RaiseMainThreadRequired;
  if lRefused and StartDeferredBatch<t>(aTopicName, aTopic, DeferredItems<t>(aSubs, aValue, lCount), aDispatch) then
    Exit;
  if lLanes <> 0 then
    PostToLanes<t>(aTopicName, aTopic, aSubs, aValue, aDispatch);
  if (lCount <> 0) and not lRefused then
    StartDeferredBatch<t>(aTopicName, aTopic, DeferredItems<t>(aSubs, aValue, lCount), aDispatch);
end;

procedure TmaxBus.PostToLanes<t>(const aTopicName: TmaxString; aTopic: TTypedTopic<t>;
  const aSubs: TArray<TTypedSubscriber<t>>; const aValue: t; var aDispatch: TTypedDispatch);
var
  lPost: Integer;
  lRunner: IAsyncRunner;
begin
  lPost := 0;
  TmaxTopicBase.EnterBusy(aTopic);
  try
    lRunner := AppendAsyncLocked<t>(aTopicName, aTopic, aSubs, aValue, lPost);
  finally
    TMonitor.Exit(aTopic);
  end;
  if lRunner <> nil then
    try
      lRunner.Submit(lPost);
    except
      on e: EmaxDispatchError do
        MergeDispatchError(e, aDispatch.Errors, aDispatch.Details);
    end;
end;

// The caller submits the returned runner after it leaves the monitor. Zero asks for a new post.
function TmaxBus.AppendAsyncLocked<t>(const aTopicName: TmaxString; aTopic: TTypedTopic<t>;
  const aSubs: TArray<TTypedSubscriber<t>>; const aValue: t; var aPost: Integer): IAsyncRunner;
begin
  Result := nil;
  if AppendLanesLocked<t>(aTopic, aSubs, aValue, aPost) and aTopic.fCrew.GrantLocked then
    Result := TCrewRunner<t>.Create(Self, aTopicName, aTopic);
end;

// The values wait until a later call grants a worker.
function TmaxBus.AppendLanesLocked<t>(aTopic: TTypedTopic<t>; const aSubs: TArray<TTypedSubscriber<t>>;
  const aValue: t; var aPost: Integer): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 0 to High(aSubs) do
    // Clear deactivates its subscribers, so an active lane belongs to the current crew.
    if (aSubs[i].Lane <> nil) and (aSubs[i].StateObj.fActive <> 0) then
    begin
      if aPost = 0 then
        aPost := aTopic.fCrew.NextPostLocked;
      aTopic.fCrew.AppendLocked(aSubs[i].Lane, aValue, aPost, i);
      Result := True;
    end;
end;

{ TCrewRunner<T> }

constructor TCrewRunner<T>.Create(aBus: TmaxBus; const aTopicName: TmaxString; aTopic: TTypedTopic<T>);
begin
  inherited Create;
  fBus := aBus;
  fLifetime := aBus.fLifetime;
  fTopic := aTopic;
  fTopicName := aTopicName;
  fCrew := aTopic.fCrew;
  fCrewRef := aTopic.fCrewRef;
end;

function TCrewRunner<T>.TryGrant: Boolean;
begin
  TmaxTopicBase.EnterBusy(fTopic);
  try
    Result := fCrew.GrantLocked;
  finally
    TMonitor.Exit(fTopic);
  end;
end;

procedure TCrewRunner<T>.Wake;
begin
  if TryGrant then
    Submit(0);
end;

// Waits a moment for more work. True when the worker's own lane received a value.
function TCrewRunner<T>.Search(aLane: TLaneQueue<T>; var aSearching: Boolean): Boolean;
var
  lSpin: Integer;
begin
  if not aSearching and (fCrew.fFirst = nil) then
    aSearching := AtomicCmpExchange(fCrew.fSearching, 1, 0) = 0;
  lSpin := 0;
  // The publisher is often mid-burst. A short wait is cheaper than waking another worker.
  while aSearching and (lSpin < cSpins) and (fCrew.fFirst = nil) and (fCrew.fClosed = 0) and
    ((aLane = nil) or not aLane.HasMore) do
  begin
    TThread.SpinWait(20);
    Inc(lSpin);
  end;
  Result := (aLane <> nil) and (fCrew.fClosed = 0) and aLane.HasMore;
  if Result and aSearching then
  begin
    aSearching := False;
    // A publisher adds its lanes before it reads this flag. Either it submits a worker or we see its lanes.
    AtomicExchange(fCrew.fSearching, 0);
    if fCrew.fFirst <> nil then
      Wake;
  end;
end;

// Gives the current lane back and takes the next waiting one. False ends this worker.
function TCrewRunner<T>.SwitchLane(var aLane: TLaneQueue<T>; var aItem: TLaneItem<T>; var aSearching: Boolean): Boolean;
var
  lGranted: Boolean;
  lIdle: TLaneQueue<T>;
begin
  lIdle := nil;
  TmaxTopicBase.EnterBusy(fTopic);
  try
    if fCrew.fClosed <> 0 then
      Exit(False);
    if (aLane <> nil) and ((aLane.fMode = Parallel) or fCrew.ReturnLocked(aLane)) then
      lIdle := aLane;
    aLane := fCrew.TakeLocked(fTopic, aItem);
    Result := aLane <> nil;
    if not Result then
      Dec(fCrew.fWorkers);
    if aSearching then
      AtomicExchange(fCrew.fSearching, 0);
    aSearching := False;
    lGranted := fCrew.GrantLocked;
  finally
    TMonitor.Exit(fTopic);
  end;
  // Submit first. Releasing the lane may run code that fails.
  if lGranted then
    Submit(0);
  if lIdle <> nil then
    lIdle._Release;
end;

function TCrewRunner<T>.Next(var aLane: TLaneQueue<T>; var aItem: TLaneItem<T>; var aSearching: Boolean): Boolean;
var
  lOwned: TLaneQueue<T>;
begin
  lOwned := aLane;
  if (lOwned <> nil) and (lOwned.fMode = Parallel) then
    lOwned := nil;
  repeat
    if (lOwned <> nil) and lOwned.TryTake(fTopic) then
      Exit(True);
  until not Search(lOwned, aSearching);
  Result := SwitchLane(aLane, aItem, aSearching);
  if Result and (aLane.fMode = Async) then
    // Only its owner takes from an Async lane, and a waiting lane always holds a value.
    Result := aLane.TryTake(fTopic);
end;

procedure TCrewRunner<T>.Submit(aPost: Integer);
var
  lAgain: Boolean;
  lFailure: EmaxDispatchError;
begin
  lFailure := nil;
  lAgain := True;
  while lAgain do
    try
      lAgain := not SubmitOnce;
      // Only rejections before the first accepted worker still belong to the post.
      aPost := 0;
      lAgain := lAgain and TryGrant;
    except
      on e: Exception do
        lAgain := Reject(e, aPost, lFailure);
    end;
  if lFailure <> nil then
    raise lFailure;
end;

// False when the worker already paused and left the next submission to us.
function TCrewRunner<T>.SubmitOnce: Boolean;
var
  lHandoff: Integer;
  lKey: Pointer;
  lRunner: IAsyncRunner;
  lScheduler: IEventNexusScheduler;
begin
  lRunner := Self;
  lHandoff := 0;
  lScheduler := fBus.Scheduler;
  lKey := Pointer(lScheduler);
  lScheduler.RunAsync(
    procedure
    begin
      lRunner.Run(@lHandoff, lKey);
    end);
  Result := AtomicCmpExchange(lHandoff, 1, 0) <> 2;
end;

// Takes the first waiting value that still has a subscriber.
function TCrewRunner<T>.DropLocked(out aLane: TLaneQueue<T>; var aItem: TLaneItem<T>): Boolean;
begin
  aLane := fCrew.TakeLocked(fTopic, aItem);
  Result := aLane <> nil;
  if Result and (aLane.fMode = Async) then
  begin
    aLane.TryTake(fTopic);
    aLane.MoveItemTo(aItem);
    aLane._AddRef;
    if fCrew.ReturnLocked(aLane) then
      aLane._Release;
  end;
end;

// A failing destructor must not stop the caller from submitting the next worker.
procedure TCrewRunner<T>.ReleaseLost(aLane: TLaneQueue<T>; var aItem: TLaneItem<T>);
begin
  try
    try
      aItem.Value := Default(T);
    finally
      aLane._Release;
    end;
  except
    on e: Exception do
      TmaxTopicBase.ReportAsyncError(fTopicName, e);
  end;
end;

// Without another worker, the first waiting value is lost. True when the caller must submit again.
function TCrewRunner<T>.Reject(aError: Exception; aPost: Integer; var aFailure: EmaxDispatchError): Boolean;
var
  lErrors: EmaxDispatchError;
  lItem: TLaneItem<T>;
  lLane: TLaneQueue<T>;
begin
  lLane := nil;
  TmaxTopicBase.EnterBusy(fTopic);
  try
    AtomicExchange(fCrew.fSearching, 0);
    Dec(fCrew.fWorkers);
    if (fCrew.fClosed <> 0) or (fCrew.fWorkers <> 0) or not DropLocked(lLane, lItem) then
      Exit(False);
    Result := fCrew.GrantLocked;
  finally
    TMonitor.Exit(fTopic);
  end;
  lErrors := nil;
  if (lLane.fStateObj.fActive <> 0) and (lItem.Post = TLaneCrew<T>.cReplay) then
  begin
    // The subscription stays, and its statistics show the lost replay.
    fTopic.AddException(lLane.fEpoch);
    TmaxTopicBase.ReportAsyncError(fTopicName, aError);
  end else if lLane.fStateObj.fActive <> 0 then
    TmaxBus.AddDispatchError(TmaxBus.DispatchErrorDetail(fTopicName, lLane.fMode, lLane.fToken,
      TmaxDispatchSubscriberKind.Exact, lItem.Index, aError), lErrors);
  ReleaseLost(lLane, lItem);
  if lErrors = nil then
    Exit;
  try
    if lItem.Post <> aPost then
      TmaxTopicBase.ReportAsyncError(fTopicName, lErrors)
    else begin
      if aFailure = nil then
        aFailure := EmaxDispatchError.Create(TmaxExceptionList.Create(True));
      TmaxBus.MergeDispatchError(lErrors, aFailure);
    end;
  finally
    lErrors.Free;
  end;
end;

procedure TCrewRunner<T>.Run(aHandoff: PInteger; aScheduler: Pointer);
var
  lLane: TLaneQueue<T>;
  lPin: ImaxBus;
begin
  if not fLifetime.TryEnter(lPin) then
    Exit;
  lLane := nil;
  try
    try
      Work(lLane, aHandoff, aScheduler);
    except
      on e: Exception do
      begin
        // A payload or handler failed while we released it. Other values may still wait for a worker.
        TmaxTopicBase.ReportAsyncError(fTopicName, e);
        if lLane <> nil then
        begin
          Pause(lLane);
          Wake;
        end;
      end;
    end;
  finally
    // An early exit still owns the lane. The crew must not keep a pointer to a freed one.
    if lLane <> nil then
      Pause(lLane);
    fLifetime.Leave(lPin);
  end;
end;

procedure TCrewRunner<T>.Work(var aLane: TLaneQueue<T>; aHandoff: PInteger; aScheduler: Pointer);
var
  lDeadline: UInt64;
  lItem: TLaneItem<T>;
  lPaused, lSearching: Boolean;
begin
  lPaused := False;
  lSearching := True;
  lDeadline := TThread.GetTickCount64 + cQuantumMs;
  while not lPaused and Next(aLane, lItem, lSearching) do
  begin
    if fLifetime.Abandoned then
      Exit;
    if aLane.fMode = Async then
    begin
      Deliver(aLane, aLane.fHead.fItems[aLane.fItem]);
      aLane.ReleaseItem;
    end else begin
      Deliver(aLane, lItem);
      lItem.Value := Default(T);
    end;
    // Give other topics a turn, and never hold a replaced scheduler for a second handler.
    lPaused := (Pointer(fBus.fAsync) <> aScheduler) or (TThread.GetTickCount64 >= lDeadline);
  end;
  if not lPaused then
    Exit;
  Pause(aLane);
  if AtomicExchange(aHandoff^, 2) = 1 then
    Wake;
end;

// Ends this worker's hold on its lane and always clears aLane.
procedure TCrewRunner<T>.Pause(var aLane: TLaneQueue<T>);
var
  lIdle: TLaneQueue<T>;
begin
  lIdle := aLane;
  aLane := nil;
  TmaxTopicBase.EnterBusy(fTopic);
  try
    if fCrew.fClosed = 0 then
    begin
      Dec(fCrew.fWorkers);
      // The list keeps the reference of a lane that still holds values.
      if (lIdle.fMode = Async) and not fCrew.ReturnLocked(lIdle) then
        lIdle := nil;
    end;
  finally
    TMonitor.Exit(fTopic);
  end;
  if lIdle <> nil then
    lIdle._Release;
end;

procedure TCrewRunner<T>.Deliver(aLane: TLaneQueue<T>; const aItem: TLaneItem<T>);
var
  lFrame: TmaxInvocation;
  lRemove: Boolean;
  lStack: PPmaxInvocation;
  lState: TmaxSubscriptionState;
begin
  lState := aLane.fStateObj;
  if not lState.TryAdmit then
    Exit;
  lStack := TmaxSubscriptionState.InvocationStack;
  lFrame.State := lState;
  lFrame.Previous := lStack^;
  lFrame.fPostingTopic := nil;
  lStack^ := @lFrame;
  lRemove := not aLane.fTarget.IsAlive;
  try
    if not lRemove then
    begin
      if Assigned(gDispatchTrace) then
        TmaxBus.InvokeTraced<T>(fTopicName, aLane.fMode, aLane.fToken, aLane.fHandler, aItem.Value,
          aItem.Index)
      else
        aLane.fHandler(aItem.Value);
      fTopic.AddDelivered(aLane.fEpoch, 1);
    end;
    lStack^ := lFrame.Previous;
    lState.Retire;
  except
    on e: Exception do
    begin
      fTopic.AddException(aLane.fEpoch);
      lStack^ := lFrame.Previous;
      lState.Retire;
      lRemove := aLane.fTarget.AutoRemoveOnFault and ((e is EAccessViolation) or (e is EInvalidPointer));
      if not lRemove then
        TmaxTopicBase.ReportAsyncError(fTopicName, e);
    end;
  end;
  if lRemove then
    fTopic.RemoveByToken(aLane.fToken);
end;

// A separate frame prevents the scheduled callback from holding a reference to itself.
procedure StartDelayedFallback(aInvokePost: TmaxProc; aDelayMs: Cardinal);
var
  lThread: TThread;
begin
  lThread := TThread.CreateAnonymousThread(
    procedure
    begin
      if aDelayMs > 0 then
        Sleep(aDelayMs);
      aInvokePost();
    end);
  lThread.FreeOnTerminate := True;
  lThread.Start;
end;

procedure TmaxBus.RunCoalesceFlush(const aScheduled: TmaxProc; aWindowUs: Integer);
var
  lDelayUs: Integer;
begin
  lDelayUs := aWindowUs;
  if lDelayUs <= 0 then
    lDelayUs := 1;
  try
    Scheduler.RunDelayed(aScheduled, lDelayUs);
  except
    try
      StartDelayedFallback(aScheduled, CeilDelayMs(lDelayUs));
    except
      // Only a failed worker creation may force progress on the posting thread.
      if aWindowUs > 0 then
        TThread.Sleep(CeilDelayMs(lDelayUs));
      aScheduled();
    end;
  end;
end;

procedure TmaxBus.AutoUnsubscribeInstance(const aInstance: TObject);
var
  lList: TmaxSubList;
  lSubs: TArray<ImaxSubscription>;
  i: Integer;
begin
  if aInstance = nil then
    Exit;
  TMonitor.Enter(fAutoSubsLock);
  try
    if not fAutoSubs.TryGetValue(aInstance, lList) or (lList = nil) then
      Exit;
    lSubs := lList.ToArray;
    fAutoSubs.Remove(aInstance);
  finally
    TMonitor.Exit(fAutoSubsLock);
  end;
  for i := 0 to High(lSubs) do
    if lSubs[i] <> nil then
      lSubs[i].Unsubscribe;
end;

procedure TmaxBus.AutoSubscribeInstance(const aInstance: TObject; const aMembers: TmaxSubList);
const
  cRttiMethodFlagAbstract = 1 shl 7;
var
  lCtx: TRttiContext;
  lGroup: TmaxSubList;
  lPending: TObjectList<TmaxAutoBridgeEntry>;
  lSignal: TNamedRegistration;
  lSignals: TArray<TNamedRegistration>;
  lType: TRttiType;

  function MethodIsAbstract(const aMethod: TRttiMethod): boolean;
  begin
    Result := aMethod.CodeAddress = nil;
    if Result then
      Exit;
    Result := aMethod.HasExtendedInfo and ((PVmtMethodExEntry(aMethod.Handle)^.Flags and cRttiMethodFlagAbstract) <> 0);
  end;

  function SubscriptionAttribute(const aType: TRttiType; aMethod: TRttiMethod): maxSubscribeAttribute;
  var
    lAttr: TCustomAttribute;
  begin
    Result := nil;
    for lAttr in aMethod.GetAttributes do
      if lAttr is maxSubscribeAttribute then
      begin
        if Result <> nil then
          raise EmaxInvalidSubscription.CreateFmt('Multiple maxSubscribe attributes on %s.%s', [aType.ToString, aMethod.Name]);
        Result := lAttr as maxSubscribeAttribute;
      end;
  end;

  procedure CheckSubscriptionParameter(const aType: TRttiType; aMethod: TRttiMethod; aParam: TRttiParameter);
  var
    lFlags: TParamFlags;
  begin
    if aParam.ParamType = nil then
      raise EmaxInvalidSubscription.CreateFmt('Unable to resolve parameter type for %s.%s', [aType.ToString, aMethod.Name]);
    lFlags := aParam.Flags;
    if pfArray in lFlags then
      raise EmaxInvalidSubscription.CreateFmt('Open array parameter on %s.%s requires a separate bound',
        [aType.ToString, aMethod.Name]);
    if (pfVar in lFlags) or (pfOut in lFlags) then
      raise EmaxInvalidSubscription.CreateFmt('Parameter of %s.%s must be passed by value or const', [aType.ToString, aMethod.Name]);
  end;

  procedure ProcessType(const aType: TRttiType);
  var
    lMethod: TRttiMethod;
    lAttrInstance: maxSubscribeAttribute;
    lParams: TArray<TRttiParameter>;
    lSub: ImaxSubscription;
    lMethodPtr: TMethod;
    lRegistration: TNamedRegistration;
  begin
    for lMethod in aType.GetMethods do
    begin
      if lMethod.Parent <> aType then
        Continue;
      if not (lMethod.Visibility in [mvPublic, mvProtected, mvPublished]) then
        Continue;
      lAttrInstance := SubscriptionAttribute(aType, lMethod);
      if lAttrInstance = nil then
        Continue;
      if lMethod.IsClassMethod then
        raise EmaxInvalidSubscription.CreateFmt('Class method %s.%s cannot be subscribed', [aType.ToString, lMethod.Name]);
      if lMethod.IsConstructor then
        raise EmaxInvalidSubscription.CreateFmt('Constructor %s.%s cannot be subscribed', [aType.ToString, lMethod.Name]);
      if lMethod.IsDestructor then
        raise EmaxInvalidSubscription.CreateFmt('Destructor %s.%s cannot be subscribed', [aType.ToString, lMethod.Name]);
      if lMethod.CallingConvention <> ccReg then
        raise EmaxInvalidSubscription.CreateFmt('Method %s.%s must use the default calling convention',
          [aType.ToString, lMethod.Name]);
      if lMethod.MethodKind <> mkProcedure then
        raise EmaxInvalidSubscription.CreateFmt('Method %s.%s must be a procedure', [aType.ToString, lMethod.Name]);
      lParams := lMethod.GetParameters;
      if Length(lParams) > 1 then
        raise EmaxInvalidSubscription.CreateFmt('Method %s.%s must have at most one parameter', [aType.ToString, lMethod.Name]);

      if MethodIsAbstract(lMethod) then
        raise EmaxInvalidSubscription.CreateFmt('Method %s.%s is abstract and cannot be subscribed', [aType.ToString, lMethod.Name]);
      lMethodPtr.Code := lMethod.CodeAddress;
      lMethodPtr.Data := aInstance;
      if Length(lParams) = 0 then
      begin
        if lAttrInstance.Name = '' then
          raise EmaxInvalidSubscription.CreateFmt('Method %s.%s must have exactly one parameter for typed topics',
            [aType.ToString, lMethod.Name]);
        lSub := PrepareNamed(lAttrInstance.Name, MakeNamedAutoMethodProc(lMethodPtr),
          lAttrInstance.Delivery, aInstance, lRegistration);
        lSignals := lSignals + [lRegistration];
      end else begin
        CheckSubscriptionParameter(aType, lMethod, lParams[0]);
        lSub := AddAutoBridgeSubscription(lParams[0], lAttrInstance, lMethodPtr, lPending);
      end;

      if lSub = nil then
        raise EmaxInvalidSubscription.CreateFmt('Failed to subscribe %s.%s', [aType.ToString, lMethod.Name]);
      if aMembers <> nil then
        aMembers.Add(lSub);
      lGroup.Add(lSub);
    end;
  end;

begin
  if aInstance = nil then
    Exit;
  AutoUnsubscribeInstance(aInstance);
  lCtx := TRttiContext.Create;
  lPending := TObjectList<TmaxAutoBridgeEntry>.Create(True);
  lGroup := TmaxSubList.Create;
  try
    lType := lCtx.GetType(aInstance.ClassType);
    while lType <> nil do
    begin
      ProcessType(lType);
      lType := lType.BaseType;
    end;
    if lGroup.Count = 0 then
      Exit;
    // A replay can unsubscribe or rebind the receiver. Remember the entire group first.
    TMonitor.Enter(fAutoSubsLock);
    try
      fAutoSubs.Add(aInstance, lGroup);
      lGroup := nil;
    finally
      TMonitor.Exit(fAutoSubsLock);
    end;
    for lSignal in lSignals do
      PublishNamedSubscription(lSignal);
    PublishAttributed(lPending);
  finally
    lGroup.Free;
    lPending.Free;
    lCtx.Free;
  end;
  ReplayToInstance(aInstance);
end;

{ TmaxBus }

function TmaxBus.TryPostMailboxTypedDispatchItem<t>(aTopic: TTypedTopic<t>; const aSub: TTypedSubscriber<t>;
  const aValue: t; var aRejected: Boolean): Boolean;
var
  lCoalesceIdentity: TmaxString;
  lCoalesceKey: TmaxString;
  lItem: ImaxMailboxWorkItem;
  lMailboxGeneration: Int64;
begin
  Result := False;
  lMailboxGeneration := CurrentMailboxGeneration;
  if TInterlocked.CompareExchange(fMailboxClearActive, 0, 0) <> 0 then
  begin
    aRejected := True;
    aTopic.AddDropped;
    Exit;
  end;

  // Clear raises the generation first and deactivates later. An inactive subscription must not enter the new one.
  if not aSub.State.IsActive then
    Exit;

  if Assigned(aSub.MailboxCoalesceKeyOf) then
  begin
    lCoalesceKey := aSub.MailboxCoalesceKeyOf(aValue);
    // Each pending work item retains its unique subscription state until dequeue or purge.
    lCoalesceIdentity := UIntToStr(NativeUInt(Pointer(aSub.State))) + #1 + lCoalesceKey;
  end;

  // Keep the item alive across the const call, including rejection.
  lItem := TMailboxTypedDispatchItem<t>.Create(Self, lMailboxGeneration, aTopic, aSub.Handler, aValue, aSub.Token, aSub.State);
  if Assigned(aSub.MailboxCoalesceKeyOf) then
    Result := aSub.MailboxInternal.TryPostCoalescedItem(lCoalesceIdentity, lItem)
  else
    Result := aSub.MailboxInternal.TryPostItem(lItem);

  if not Result then
  begin
    if not aSub.State.IsActive then
      Exit;
    aRejected := True;
    aTopic.AddDropped;
    Exit;
  end;

  if (TInterlocked.CompareExchange(fMailboxClearActive, 0, 0) <> 0) or
    (CurrentMailboxGeneration <> lMailboxGeneration) then
    aSub.MailboxInternal.PurgeOwner(Self, CurrentMailboxGeneration);
end;

procedure TmaxBus.DispatchTypedSubscribers<t>(const aTopicName: TmaxString; const aTopic: TTypedTopic<t>;
  const aSubs: TArray<TTypedSubscriber<t>>;
    const aValue: t; aRaiseMainThreadRequired: boolean);
var
  lAnyAccepted: Boolean;
  lMailboxAccepted: Boolean;
begin
  DispatchTypedSubscribers<t>(aTopicName, aTopic, aSubs, aValue, aRaiseMainThreadRequired, lAnyAccepted,
    lMailboxAccepted);
end;

procedure TmaxBus.DispatchTypedSubscribers<t>(const aTopicName: TmaxString; const aTopic: TTypedTopic<t>;
  const aSubs: TArray<TTypedSubscriber<t>>;
    const aValue: t; aRaiseMainThreadRequired: boolean;
  out aAnyAccepted, aMailboxAccepted: Boolean);
var
  lDispatch: TTypedDispatch;
  lFailure: EmaxDispatchError;
  lEpoch: Integer;
  lHasDeferred: Boolean;
begin
  lEpoch := aTopic.Epoch;
  lDispatch := Default(TTypedDispatch);
  lDispatch.RaiseMainThreadRequired := aRaiseMainThreadRequired;
  lHasDeferred := aTopic.HasDeferredSubscribers;
  lFailure := nil;
  lDispatch.Delivered := InvokePosting<t>(aTopicName, aTopic, aSubs, aValue, aRaiseMainThreadRequired, lFailure);
  if lFailure <> nil then
    try
      MergeDispatchError(lFailure, lDispatch.Errors, lDispatch.Details);
    finally
      lFailure.Free;
    end;
  try
    if lHasDeferred then
      CollectDeferred<t>(aTopicName, aTopic, aSubs, aValue, lDispatch);
  finally
    if lDispatch.Delivered > 0 then
      aTopic.AddDelivered(lEpoch, lDispatch.Delivered);
  end;
  aMailboxAccepted := lDispatch.MailboxAccepted;
  aAnyAccepted := not lDispatch.MailboxRejected or (lDispatch.Delivered > 0) or
    lDispatch.DeferredAccepted or aMailboxAccepted;
  if lDispatch.Errors <> nil then
    raise EmaxDispatchError.Create(lDispatch.Errors, lDispatch.Details);
end;

procedure TmaxBus.ScheduleTypedCoalesce<t>(const aTopicName: TmaxString;
  aTopic: TTypedTopic<t>; aEpoch: Int64; aWindowUs: Integer);
var
  lScheduled: TmaxProc;
begin
  lScheduled :=
    procedure
    var
      lEvents: TArray<TPendingEvent<t>>;
    begin
      if aTopic.QueueFlush(aEpoch,
        procedure
        var
          lEvtIdx: Integer;
        begin
          TTypedTopic<t>.SortPending(lEvents);
          for lEvtIdx := 0 to High(lEvents) do
          begin
            try
              DispatchTypedSubscribers<t>(aTopicName, aTopic, lEvents[lEvtIdx].Subs, lEvents[lEvtIdx].Value, False);
            except
              on e: EmaxDispatchError do
                TmaxTopicBase.ReportAsyncError(aTopicName, e);
            end;
          end;
        end, lEvents) then
        ScheduleTypedCoalesce<t>(aTopicName, aTopic, aEpoch, aWindowUs);
    end;
  RunCoalesceFlush(Guarded(lScheduled), aWindowUs);
end;

procedure TmaxBus.PublishMetricTypedTopic(const aKey: PTypeInfo; const aTopic: TmaxTopicBase);
begin
  if (aKey = nil) or (aTopic = nil) then
    Exit;
  fMetricsLock.BeginWrite;
  try
    fMetricsIndex := fMetricsIndex.AddTyped(aKey, aTopic);
  finally
    fMetricsLock.EndWrite;
  end;
end;

procedure TmaxBus.PublishMetricNamedTopic(const aNameKey: TmaxString; const aTopic: TmaxTopicBase);
begin
  if (aNameKey = '') or (aTopic = nil) then
    Exit;
  fMetricsLock.BeginWrite;
  try
    fMetricsIndex := fMetricsIndex.AddNamed(aNameKey, aTopic);
  finally
    fMetricsLock.EndWrite;
  end;
end;

procedure TmaxBus.PublishMetricNamedTypedTopic(const aNameKey: TmaxString; const aKey: PTypeInfo; const aTopic: TmaxTopicBase);
begin
  if (aNameKey = '') or (aKey = nil) or (aTopic = nil) then
    Exit;
  fMetricsLock.BeginWrite;
  try
    fMetricsIndex := fMetricsIndex.AddNamedTyped(aNameKey, aKey, aTopic);
  finally
    fMetricsLock.EndWrite;
  end;
end;

procedure TmaxBus.PublishMetricGuidTopic(const aKey: TGuid; const aTopic: TmaxTopicBase);
begin
  if (aTopic = nil) or IsEqualGUID(aKey, cGuidNull) then
    Exit;
  fMetricsLock.BeginWrite;
  try
    fMetricsIndex := fMetricsIndex.AddGuid(aKey, aTopic);
  finally
    fMetricsLock.EndWrite;
  end;
end;

function TmaxBus.CurrentMailboxGeneration: Int64;
begin
  Result := TInterlocked.Read(fMailboxGeneration);
end;

// Register mailbox instances so Clear can purge queued bus-owned mailbox work.
procedure TmaxBus.RegisterMailbox(const aMailbox: ImaxBusMailbox);
var
  i: Integer;
  lOwner, lKnown: TObject;
  lReference: ImaxMailboxReference;
begin
  lReference := MailboxReference(aMailbox);
  lOwner := lReference.Identity;
  if lOwner = nil then
    Exit;
  TMonitor.Enter(fMailboxLock);
  try
    for i := fMailboxes.Count - 1 downto 0 do
    begin
      lKnown := fMailboxes[i].Identity;
      if lKnown = lOwner then
        Exit;
      if lKnown = nil then
        fMailboxes.Delete(i);
    end;
    fMailboxes.Add(lReference);
  finally
    TMonitor.Exit(fMailboxLock);
  end;
end;

function TmaxBus.SnapshotMailboxes: TArray<ImaxBusMailbox>;
var
  i, lCount: Integer;
begin
  TMonitor.Enter(fMailboxLock);
  try
    SetLength(Result, fMailboxes.Count);
    lCount := 0;
    for i := fMailboxes.Count - 1 downto 0 do
    begin
      Result[lCount] := fMailboxes[i].Pin;
      if Result[lCount] = nil then
        fMailboxes.Delete(i)
      else
        Inc(lCount);
    end;
    SetLength(Result, lCount);
  finally
    TMonitor.Exit(fMailboxLock);
  end;
end;

{ TBusLifetime }

constructor TBusLifetime.Create(aOwner: TmaxBus);
begin
  inherited Create;
  fOwner := aOwner;
end;

function TmaxBus.PinOwner(aExistingPins: Integer; out aPin: ImaxBus): Boolean;
var
  lCount: Integer;
begin
  // The lifetime monitor excludes teardown. A concurrent final _Release
  // may already have reached zero, so never increment from zero.
  aPin := nil;
  repeat
    lCount := TInterlocked.CompareExchange(fRefCount, 0, 0);
    // Already admitted callbacks cannot admit new ones after the last outside release.
    if lCount <= aExistingPins then
      Exit(lCount = 0);
  until TInterlocked.CompareExchange(fRefCount, lCount + 1, lCount) = lCount;
  // Hand over that one reference. A second temporary one would look like an outside owner to Abandoned.
  Pointer(aPin) := fSelfRef;
  Result := True;
end;

// Drops the reference together with its pin. The caller releases the last one, because that destroys the bus.
procedure TmaxBus.UnpinOwner(var aPin: ImaxBus);
var
  lCount: Integer;
begin
  repeat
    lCount := TInterlocked.CompareExchange(fRefCount, 0, 0);
    if lCount <= 1 then
      Exit;
  until TInterlocked.CompareExchange(fRefCount, lCount - 1, lCount) = lCount;
  Pointer(aPin) := nil;
end;

function TBusLifetime.TryEnter(out aPin: ImaxBus): Boolean;
begin
  TMonitor.Enter(Self);
  try
    // Abandoned looks without the monitor. Count the pin, then the entry, then take the reference.
    Inc(fPins);
    Inc(fEntries);
    Result := (fOwner <> nil) and fOwner.PinOwner(fPins - 1, aPin);
    if aPin <> nil then
      Exit;
    Dec(fPins);
    // A manually owned TmaxBus has no interface reference to retain.
    if Result then
      Inc(fManualUsers);
  finally
    TMonitor.Exit(Self);
  end;
end;

procedure TBusLifetime.Leave(var aPin: ImaxBus);
begin
  TMonitor.Enter(Self);
  try
    if aPin <> nil then
    begin
      fOwner.UnpinOwner(aPin);
      // Only our reference is left, so the bus ends with it. Nobody may enter before the caller releases it.
      if aPin <> nil then
        fOwner := nil;
      Dec(fPins);
      Exit;
    end;
    Dec(fManualUsers);
    if fManualUsers = 0 then
      TMonitor.PulseAll(Self);
  finally
    TMonitor.Exit(Self);
  end;
end;

// Called from an admitted callback or by the thread still posting to a manually owned bus.
function TBusLifetime.Abandoned: Boolean;
var
  lEntries, lPins: Integer;
begin
  if fManualUsers <> 0 then
    Exit(fOwner = nil);
  // Every pin also owns a reference. Any difference is a reference held outside the bus.
  lEntries := fEntries;
  lPins := fPins;
  if lPins = 0 then
    Exit(False);
  if (fOwner.fRefCount > lPins) and (fEntries = lEntries) then
    Exit(False);
  TMonitor.Enter(Self);
  try
    Result := (fOwner = nil) or ((fPins > 0) and (fOwner.fRefCount = fPins));
  finally
    TMonitor.Exit(Self);
  end;
end;

function TBusLifetime.Attached: Boolean;
begin
  TMonitor.Enter(Self);
  try
    Result := fOwner <> nil;
  finally
    TMonitor.Exit(Self);
  end;
end;

procedure TBusLifetime.Close;
begin
  TMonitor.Enter(Self);
  try
    fOwner := nil;
    while fManualUsers <> 0 do
      TMonitor.Wait(Self, Cardinal(-1));
  finally
    TMonitor.Exit(Self);
  end;
end;

function TmaxBus.Guarded(const aHandler: TmaxProc): TmaxProc;
var
  lLifetime: ImaxBusLifetime;
begin
  lLifetime := fLifetime;
  Result :=
    procedure
    var
      lPin: ImaxBus;
    begin
      if not lLifetime.TryEnter(lPin) then
        Exit;
      try
        aHandler();
      finally
        lLifetime.Leave(lPin);
      end;
    end;
end;

{ TmaxBus }

constructor TmaxBus.Create(const aAsync: IEventNexusScheduler);
begin
  inherited Create;
  fLifetime := TBusLifetime.Create(Self);
  fSelfRef := Pointer(ImaxBus(Self));
  fAsync := aAsync;
  fTypedLock := TmaxMonitorObject.Create;
  fNamedLock := TmaxMonitorObject.Create;
  fNamedTypedLock := TmaxMonitorObject.Create;
  fGuidLock := TmaxMonitorObject.Create;
  fNamedWildcardLock := TmaxMonitorObject.Create;
  fMetricsIndex := TmaxMetricsIndex.CreateEmpty;
  fTyped := TmaxTypeTopicDict.Create([doOwnsValues]);
  fNamed := TmaxNameTopicDict.Create([doOwnsValues], gTopicNames);
  fNamedTyped := TmaxNameTypeTopicDict.Create([doOwnsValues], gTopicNames);
	fGuid := TmaxGuidTopicDict.Create([doOwnsValues]);
	fStickyTypes := TmaxBoolDictOfTypeInfo.Create;
	fStickyNames := TmaxBoolDictOfString.Create(gTopicNames);
	fPresetTypes := TmaxPresetDictOfTypeInfo.Create;
  fPresetNames := TmaxPresetDictOfString.Create(gTopicNames);
  fPresetGuids := TmaxPresetDictOfGuid.Create;
  fNamedWildcardNextToken := 1;
  fAutoSubsLock := TmaxMonitorObject.Create;
  fAutoSubs := TmaxAutoSubDict.Create([doOwnsValues], ReceiverIdentity);
  fAutoBridgeLock := TmaxMonitorObject.Create;
  fAutoBridgeSubs := TObjectList<TmaxAutoBridgeEntry>.Create(True);
  fAutoBridgeCount := 0;
  fAutoBridgeNextToken := 1;
  fDelayedPostEpoch := 0;
  fMailboxClearActive := 0;
  fMailboxGeneration := 0;
  fMailboxLock := TmaxMonitorObject.Create;
  fMailboxes := TList<ImaxMailboxReference>.Create;
		fMainThreadId := TThread.CurrentThread.ThreadID;
end;

procedure TmaxBus.ScheduleDelaySlice(aDelayMs: Cardinal; aHandle: ImaxDelayedPost; aInvoke: TmaxProc);
const
  cMaxSliceMs = High(Integer) div 1000;
var
  lSlice: Integer;
  lCallback: TmaxProc;
begin
  if aDelayMs > Cardinal(cMaxSliceMs) then
  begin
    lSlice := cMaxSliceMs;
    lCallback :=
      procedure
      begin
        if aHandle.IsPending then
          ScheduleDelaySlice(aDelayMs - Cardinal(cMaxSliceMs), aHandle, aInvoke);
      end;
  end else begin
    lSlice := Integer(aDelayMs);
    lCallback := aInvoke;
  end;
  lCallback := Guarded(lCallback);
  try
    Scheduler.RunDelayed(lCallback, lSlice * 1000);
  except
    StartDelayedFallback(lCallback, lSlice);
  end;
end;

function TmaxBus.ScheduleDelayedPost(const aTopic: TmaxString; const aPostProc: TmaxProc; aDelayMs: Cardinal): ImaxDelayedPost;
var
  lEpoch: Int64;
  lHandle: ImaxDelayedPost;
  lInvokePost: TmaxProc;
begin
  lEpoch := TInterlocked.CompareExchange(fDelayedPostEpoch, 0, 0);
  lHandle := TmaxDelayedPostHandle.Create(Self, lEpoch);
  lInvokePost :=
    procedure
    begin
      if TInterlocked.CompareExchange(fDelayedPostEpoch, 0, 0) <> lEpoch then
      begin
        lHandle.Cancel;
        Exit;
      end;
      if not lHandle.Cancel then
        Exit;
      try
        if Assigned(aPostProc) then
          aPostProc();
      except
        on e: Exception do
        begin
          TmaxTopicBase.ReportAsyncError(aTopic, e);
        end;
      end;
    end;
  ScheduleDelaySlice(aDelayMs, lHandle, lInvokePost);
  Result := lHandle;
end;

function TmaxBus.Scheduler: IEventNexusScheduler;
begin
  fConfigLock.BeginRead;
  try
    Result := fAsync;
  finally
    fConfigLock.EndRead;
  end;
end;

procedure TmaxBus.SetAsyncScheduler(const aAsync: IEventNexusScheduler);
begin
  fConfigLock.BeginWrite;
  try
    fAsync := aAsync;
  finally
    fConfigLock.EndWrite;
  end;
end;

procedure TmaxBus.BeforeDestruction;
begin
  inherited;
  if fLifetime <> nil then
    fLifetime.Close;
end;

destructor TmaxBus.Destroy;
begin
  fMetricsIndex := nil;
  fTyped.Free;
  fNamedTyped.Free;
  fNamed.Free;
  fGuid.Free;
  fStickyTypes.Free;
  fStickyNames.Free;
  fPresetTypes.Free;
  fPresetNames.Free;
  fPresetGuids.Free;
  fAutoBridgeSubs.Free;
  fAutoBridgeLock.Free;
  fAutoSubs.Free;
  fAutoSubsLock.Free;
  fMailboxes.Free;
  fMailboxLock.Free;
  fNamedWildcardLock.Free;
  fGuidLock.Free;
  fNamedTypedLock.Free;
  fNamedLock.Free;
  fTypedLock.Free;
  inherited Destroy;
end;

class function TmaxBus.PolicyForPreset(aPreset: TmaxQueuePreset): TmaxQueuePolicy;
begin
  case aPreset of
    TmaxQueuePreset.State:
      begin
        Result.MaxDepth := 256;
        Result.Overflow := DropOldest;
        Result.DeadlineUs := 0;
      end;
    TmaxQueuePreset.Action:
      begin
        Result.MaxDepth := 1024;
        Result.Overflow := Deadline;
        Result.DeadlineUs := 2000;
      end;
    TmaxQueuePreset.ControlPlane:
      begin
        Result.MaxDepth := 1;
        Result.Overflow := Block;
        Result.DeadlineUs := 0;
      end;
  else
    Result.MaxDepth := 0;
    Result.Overflow := DropNewest;
    Result.DeadlineUs := 0;
  end;
end;

procedure TmaxBus.SetQueuePresetForType(const aKey: PTypeInfo; aPreset: TmaxQueuePreset);
var
  lObj: TmaxTopicBase;
  lPolicy: TmaxQueuePolicy;
  lNamePresets: TmaxPresetDictOfString;
  lKvPresetName: TPair<TmaxString, TmaxQueuePreset>;
  lKvName: TPair<TmaxString, TmaxTypeTopicDict>;
  lEffectivePreset: TmaxQueuePreset;
begin
  lNamePresets := TmaxPresetDictOfString.Create(gTopicNames);
  try
  fConfigLock.BeginWrite;
  try
    if aPreset = TmaxQueuePreset.Unspecified then
      fPresetTypes.Remove(aKey)
    else
      fPresetTypes.AddOrSetValue(aKey, aPreset);
    TInterlocked.Increment(fSettingsVersion);
    for lKvPresetName in fPresetNames do
      lNamePresets.AddOrSetValue(lKvPresetName.Key, lKvPresetName.Value);
  finally
    fConfigLock.EndWrite;
  end;

  lPolicy := PolicyForPreset(aPreset);
  TMonitor.Enter(fTypedLock);
  try
    if fTyped.TryGetValue(aKey, lObj) and (not lObj.HasExplicitPolicy) then
      lObj.SetPolicyImplicit(lPolicy);
  finally
    TMonitor.Exit(fTypedLock);
  end;

  TMonitor.Enter(fNamedTypedLock);
  try
    for lKvName in fNamedTyped do
      if lKvName.Value.TryGetValue(aKey, lObj) and (not lObj.HasExplicitPolicy) then
      begin
        lEffectivePreset := ResolveNamedOfPreset(lNamePresets, nil, lKvName.Key, aKey);
        if lEffectivePreset = TmaxQueuePreset.Unspecified then
          lEffectivePreset := aPreset;
        lObj.SetPolicyImplicit(PolicyForPreset(lEffectivePreset));
      end;
  finally
    TMonitor.Exit(fNamedTypedLock);
  end;
  finally
    lNamePresets.Free;
  end;
end;

class function TmaxBus.ResolveNamedOfPreset(const aPresetNames: TmaxPresetDictOfString;
  const aPresetTypes: TmaxPresetDictOfTypeInfo; const aNameKey: TmaxString;
  const aTypeKey: PTypeInfo): TmaxQueuePreset;
begin
  Result := TmaxQueuePreset.Unspecified;
  if (aPresetNames <> nil) and aPresetNames.TryGetValue(aNameKey, Result) then
    Exit;
  if (aPresetTypes <> nil) and aPresetTypes.TryGetValue(aTypeKey, Result) then
    Exit;
end;

procedure TmaxBus.SetQueuePresetNamed(const aNameKey: TmaxString; aPreset: TmaxQueuePreset);
var
  lObj: TmaxTopicBase;
  lTypeDict: TmaxTypeTopicDict;
  lPolicy: TmaxQueuePolicy;
  lInner: TPair<PTypeInfo, TmaxTopicBase>;
  lTypePresets: TmaxPresetDictOfTypeInfo;
  lKvPresetType: TPair<PTypeInfo, TmaxQueuePreset>;
  lEffectivePreset: TmaxQueuePreset;
begin
  lTypePresets := TmaxPresetDictOfTypeInfo.Create;
  try
  fConfigLock.BeginWrite;
  try
    if aPreset = TmaxQueuePreset.Unspecified then
      fPresetNames.Remove(aNameKey)
    else
      fPresetNames.AddOrSetValue(aNameKey, aPreset);
    TInterlocked.Increment(fSettingsVersion);
    for lKvPresetType in fPresetTypes do
      lTypePresets.AddOrSetValue(lKvPresetType.Key, lKvPresetType.Value);
  finally
    fConfigLock.EndWrite;
  end;

  lPolicy := PolicyForPreset(aPreset);
  TMonitor.Enter(fNamedLock);
  try
    if fNamed.TryGetValue(aNameKey, lObj) and (not lObj.HasExplicitPolicy) then
      lObj.SetPolicyImplicit(lPolicy);
  finally
    TMonitor.Exit(fNamedLock);
  end;

  TMonitor.Enter(fNamedTypedLock);
  try
    if fNamedTyped.TryGetValue(aNameKey, lTypeDict) then
      for lInner in lTypeDict do
        if not lInner.Value.HasExplicitPolicy then
        begin
          lEffectivePreset := ResolveNamedOfPreset(nil, lTypePresets, aNameKey, lInner.Key);
          if aPreset <> TmaxQueuePreset.Unspecified then
            lEffectivePreset := aPreset;
          lInner.Value.SetPolicyImplicit(PolicyForPreset(lEffectivePreset));
        end;
  finally
    TMonitor.Exit(fNamedTypedLock);
  end;
  finally
    lTypePresets.Free;
  end;
end;

procedure TmaxBus.SetQueuePresetGuid(const aGuid: TGuid; aPreset: TmaxQueuePreset);
var
  lObj: TmaxTopicBase;
  lPolicy: TmaxQueuePolicy;
begin
  fConfigLock.BeginWrite;
  try
    if aPreset = TmaxQueuePreset.Unspecified then
      fPresetGuids.Remove(aGuid)
    else
      fPresetGuids.AddOrSetValue(aGuid, aPreset);
    TInterlocked.Increment(fSettingsVersion);
  finally
    fConfigLock.EndWrite;
  end;

  lPolicy := PolicyForPreset(aPreset);
  TMonitor.Enter(fGuidLock);
  try
    if fGuid.TryGetValue(aGuid, lObj) and (not lObj.HasExplicitPolicy) then
      lObj.SetPolicyImplicit(lPolicy);
  finally
    TMonitor.Exit(fGuidLock);
  end;
end;

class procedure TmaxBus.InvokeDelivery(const aTopic: TmaxString; aDelivery: TmaxDelivery;
  const aHandler, aOnException: TmaxProc; aContainFailure: Boolean);
begin
  try
    aHandler();
  except
    on e: Exception do
    begin
      if Assigned(aOnException) then
        aOnException();
      if aDelivery <> Posting then
        TmaxTopicBase.ReportAsyncError(aTopic, e);
      if not aContainFailure then
        raise;
    end;
  end;
end;

function TmaxBus.DeferredDelivery(const aTopic: TmaxString; aDelivery: TmaxDelivery;
  const aHandler, aOnException: TmaxProc): TmaxProc;
begin
  Result := Guarded(
    procedure
    begin
      InvokeDelivery(aTopic, aDelivery, aHandler, aOnException, True);
    end);
end;

procedure TmaxBus.Dispatch(const aTopic: TmaxString; aDelivery: TmaxDelivery; const aHandler: TmaxProc;
  const aOnException: TmaxProc);
begin
  DispatchSubscriber(aTopic, aDelivery,
    procedure
    var
      lTrace: TInvokeTrace;
    begin
      lTrace.Start(aTopic, aDelivery, 0, -1);
      try
        aHandler();
        lTrace.Finish;
      except
        on e: Exception do
        begin
          lTrace.Finish(e);
          raise;
        end;
      end;
    end, aOnException);
end;

procedure TmaxBus.DispatchSubscriber(const aTopic: TmaxString; aDelivery: TmaxDelivery;
  const aHandler, aOnException: TmaxProc; aReplayOwner: TmaxTopicBase);
var
  lScheduler: IEventNexusScheduler;
begin
  // Keep the scheduler alive through inline Background calls on its own worker.
  try
    if aDelivery <> Posting then
      lScheduler := Scheduler;
    case aDelivery of
      Main:
        if (TThread.CurrentThread.ThreadID <> fMainThreadId) and not lScheduler.IsMainThread then
        begin
          if not IsConsole then
          begin
            lScheduler.RunOnMain(DeferredDelivery(aTopic, aDelivery, aHandler, aOnException));
            Exit;
          end;
          case gMainThreadPolicy of
            TmaxMainThreadPolicy.Strict:
              raise EmaxMainThreadRequired.CreateFmt(
                'Main delivery requires a UI main thread (topic=%s, postingTid=%d)',
                [aTopic, TThread.CurrentThread.ThreadID]);
            TmaxMainThreadPolicy.DegradeToAsync:
              begin
                lScheduler.RunAsync(DeferredDelivery(aTopic, aDelivery, aHandler, aOnException));
                Exit;
              end;
          end;
        end;
      Async, Parallel:
        begin
          lScheduler.RunAsync(DeferredDelivery(aTopic, aDelivery, aHandler, aOnException));
          Exit;
        end;
      Background:
        if (TThread.CurrentThread.ThreadID = fMainThreadId) or lScheduler.IsMainThread then
        begin
          lScheduler.RunAsync(DeferredDelivery(aTopic, aDelivery, aHandler, aOnException));
          Exit;
        end;
    end;
  except
    on e: Exception do
    begin
      if aReplayOwner = nil then
        raise;
      // A rejected replay never reaches the handler's exception counter.
      aReplayOwner.AddException(aReplayOwner.Epoch);
      TmaxTopicBase.ReportAsyncError(aTopic, e);
      Exit;
    end;
  end;
  InvokeDelivery(aTopic, aDelivery, aHandler, aOnException, aReplayOwner <> nil);
end;

function TmaxBus.TopicSettings(aKey: PTypeInfo): TTopicSettings;
begin
  Result := Default(TTopicSettings);
  Result.Key := aKey;
  Result.Metric := TypeMetricName(aKey);
  fConfigLock.BeginRead;
  try
    Result.Sticky := fStickyTypes.ContainsKey(aKey);
  finally
    fConfigLock.EndRead;
  end;
end;

function TmaxBus.GuidSettings(aKey: PTypeInfo): TTopicSettings;
begin
  Result := Default(TTopicSettings);
  Result.Key := aKey;
  Result.Family := tfGuid;
  Result.Guid := GuidForType(aKey);
  Result.Metric := GuidMetricName(Result.Guid);
  fConfigLock.BeginRead;
  try
    Result.Sticky := fStickyTypes.ContainsKey(aKey);
  finally
    fConfigLock.EndRead;
  end;
end;

function TmaxBus.NamedSettings(const aName: TmaxString; aKey: PTypeInfo): TTopicSettings;
begin
  Result := Default(TTopicSettings);
  Result.Family := tfNamed;
  Result.Name := aName;
  Result.Key := aKey;
  if aKey = nil then
    Result.Metric := NamedMetricName(aName)
  else
    Result.Metric := NamedTypeMetricName(aName, aKey);
  fConfigLock.BeginRead;
  try
    Result.Sticky := fStickyNames.ContainsKey(aName) or ((aKey <> nil) and fStickyTypes.ContainsKey(aKey));
  finally
    fConfigLock.EndRead;
  end;
end;

procedure TmaxBus.ConfigureTopic(aTopic: TmaxTopicBase; const aSettings: TTopicSettings);
begin
  aTopic.fLifetime := fLifetime;
  aTopic.fFamily := aSettings.Family;
  aTopic.fTypeKey := aSettings.Key;
  aTopic.fNameKey := aSettings.Name;
  aTopic.SetMetricName(aSettings.Metric);
  // A concurrent setter may have completed before the family lock was taken.
  RefreshSettings(aTopic, True);
end;

function TmaxBus.RequireMailbox(const aMailbox: ImaxMailbox): ImaxBusMailbox;
begin
  if aMailbox = nil then
    raise EmaxInvalidSubscription.Create('Mailbox subscription requires a mailbox');
  if not Supports(aMailbox, ImaxBusMailbox, Result) then
    raise EmaxInvalidSubscription.Create('Mailbox does not support EventNexus bus delivery');
  RegisterMailbox(Result);
end;

// Puts the retained event before every later post. The caller must pass aReplay to FinishReplay after the monitor.
procedure TmaxBus.ReplayLocked<t>(aTopic: TTypedTopic<t>; const aMetric: TmaxString;
  const aSubs: TArray<TTypedSubscriber<t>>; aRemoveOnFault: Boolean; out aReplay: TPendingReplay);
var
  lLast: t;
  lPost: Integer;
  lSub: TTypedSubscriber<t>;
begin
  aReplay := Default(TPendingReplay);
  if (aSubs = nil) or not aTopic.TryGetCached(lLast) then
    Exit;
  lPost := TLaneCrew<t>.cReplay;
  if AppendLanesLocked<t>(aTopic, aSubs, lLast, lPost) then
    aReplay.Runner := TCrewRunner<t>.Create(Self, aMetric, aTopic);
  for lSub in aSubs do
    aReplay.Queued := aReplay.Queued or (lSub.Lane = nil);
  if aReplay.Queued then
    aTopic.EnqueueLocked(ReplayStep<t>(aTopic, aMetric, aSubs, lLast, aRemoveOnFault), aReplay.Step);
end;

procedure TmaxBus.FinishReplay(aTopic: TmaxTopicBase; const aReplay: TPendingReplay);
begin
  try
    // End the claim first. An inline scheduler may run handlers that wait for space in this queue.
    if aReplay.Queued then
      aTopic.FinishDetachedStep(aReplay.Step);
  finally
    if aReplay.Runner <> nil then
      aReplay.Runner.Wake;
  end;
end;

// Replays to every subscriber without a lane.
function TmaxBus.ReplayStep<t>(aTopic: TTypedTopic<t>; const aMetric: TmaxString;
  const aSubs: TArray<TTypedSubscriber<t>>; const aValue: t; aRemoveOnFault: Boolean): TmaxProc;
begin
  Result :=
    procedure
    var
      lSub: TTypedSubscriber<t>;
    begin
      for lSub in aSubs do
        if (lSub.Mode = Posting) and lSub.State.IsActive then
          Replay<t>(aTopic, aMetric, lSub, aValue, aRemoveOnFault);
      ReplayDeferred<t>(aTopic, aMetric, aSubs, aValue);
    end;
end;

// Main and Background replays wait in line with the deferred callbacks of ordinary posts.
procedure TmaxBus.ReplayDeferred<t>(aTopic: TTypedTopic<t>; const aMetric: TmaxString;
  const aSubs: TArray<TTypedSubscriber<t>>; const aValue: t);
var
  i: Integer;
  lBatch: TDeferredBatchRunner<t>;
  lItems: TArray<TDeferredDispatchItem<t>>;
  lRunner: IDeferredBatch;
begin
  lItems := DeferredItems<t>(aSubs, aValue, Length(aSubs));
  if lItems = nil then
    Exit;
  // A replay belongs to no list.
  for i := 0 to High(lItems) do
    lItems[i].SubscriberIndex := -1;
  lBatch := TDeferredBatchRunner<t>.Create(Self, aMetric, aTopic, lItems, False);
  lRunner := lBatch;
  lBatch.fReplay := True;
  if aTopic.EnqueueDeferredBatch(lRunner, lBatch.fEpoch) then
    lRunner.Continue(0);
end;

procedure TmaxBus.Replay<t>(aTopic: TTypedTopic<t>; const aMetric: TmaxString; aSub: TTypedSubscriber<t>;
  aValue: t; aRemoveOnFault: Boolean);
begin
  DispatchSubscriber(aMetric, aSub.Mode,
    procedure
    var
      lEpoch: Integer;
      lFrame: TmaxInvocation;
      lTrace: TmaxBus.TInvokeTrace;
    begin
      lEpoch := aTopic.Epoch;
      if not EnterTypedSubscriber<t>(aTopic, aSub, lFrame) then
        Exit;
      try
        try
          lTrace.Start(aMetric, aSub.Mode, aSub.Token, -1);
          aSub.Handler(aValue);
          lTrace.Finish;
          aTopic.AddDelivered(lEpoch, 1);
        except
          on e: Exception do
          begin
            lTrace.Finish(e);
            if not (aRemoveOnFault and ((e is EAccessViolation) or (e is EInvalidPointer))) then
              raise;
            aTopic.RemoveByToken(aSub.Token);
            aTopic.AddException(lEpoch);
          end;
        end;
      finally
        aSub.State.Leave;
      end;
    end,
    procedure
    begin
      aTopic.AddException(aTopic.Epoch);
    end, aTopic);
end;

function TmaxBus.SubscribeHandler<t>(aTopic: TTypedTopic<t>; const aMetric: TmaxString; const aHandler: TmaxProcOf<t>;
      aMode: TmaxDelivery; aTarget: TObject; aTrackWeakTarget, aRemoveOnFault: Boolean): ImaxSubscription;
var
  lReplay: TPendingReplay;
  lSub: TTypedSubscriber<t>;
begin
  TMonitor.Enter(aTopic);
  try
    lSub := aTopic.RegisterSubscriber(aHandler, aMode, aTarget, aTrackWeakTarget, nil, nil, nil);
    ReplayLocked<t>(aTopic, aMetric, [lSub], aRemoveOnFault, lReplay);
  finally
    TMonitor.Exit(aTopic);
  end;
  Result := TmaxTypedSubscription<t>.Create(aTopic, lSub.Token, lSub.State);
  FinishReplay(aTopic, lReplay);
end;

function TmaxBus.AttachMailbox<t>(aTopic: TTypedTopic<t>; const aMailbox: ImaxMailbox;
  const aInternal: ImaxBusMailbox; const aHandler: TmaxProcOf<t>; const aKeyOf: TmaxKeyFunc<t>): ImaxSubscription;
var
  lLast: t;
  lRejected, lReplay: Boolean;
  lSub: TTypedSubscriber<t>;
begin
  // One step, so a concurrent post arrives either through the list or as the replay.
  TMonitor.Enter(aTopic);
  try
    lSub := aTopic.RegisterSubscriber(aHandler, TmaxDelivery.Posting, nil, True, aMailbox, aInternal, aKeyOf);
    lReplay := aTopic.TryGetCached(lLast);
  finally
    TMonitor.Exit(aTopic);
  end;
  Result := TmaxTypedSubscription<t>.Create(aTopic, lSub.Token, lSub.State);
  if lReplay and (TInterlocked.CompareExchange(fMailboxClearActive, 0, 0) = 0) then
    try
      lRejected := False;
      TryPostMailboxTypedDispatchItem<t>(aTopic, lSub, lLast, lRejected);
    except
      on e: Exception do
      begin
        aTopic.AddException(aTopic.Epoch);
        TmaxTopicBase.ReportAsyncError(aTopic.MetricName, e);
      end;
    end;
end;

function TmaxBus.SubscribeObjectHandler<t>(aTopic: TTypedTopic<t>; const aMetric: TmaxString; const aHandler: TmaxObjProcOf<t>;
      aMode: TmaxDelivery; aTrackWeakTarget: Boolean): ImaxSubscription;
var
  lTarget: TObject;
  lWrapper: TmaxProcOf<t>;
begin
  lTarget := TObject(TMethod(aHandler).Data);
  lWrapper :=
    procedure(const v: t)
    begin
      aHandler(v);
    end;
  Result := SubscribeHandler<t>(aTopic, aMetric, lWrapper, aMode, lTarget, aTrackWeakTarget,
    aTrackWeakTarget and (lTarget <> nil));
end;

function TmaxBus.EnsureTypedLocked<t>(const aSettings: TTopicSettings; out aCreated: Boolean): TTypedTopic<t>;
var
  lObj: TmaxTopicBase;
begin
  aCreated := not fTyped.TryGetValue(aSettings.Key, lObj);
  if aCreated then
  begin
    Result := TTypedTopic<t>.Create;
    try
      ConfigureTopic(Result, aSettings);
      fTyped.Add(aSettings.Key, Result);
    except
      Result.Free;
      raise;
    end;
  end else begin
    Result := lObj as TTypedTopic<t>;
    Result.SetMetricName(aSettings.Metric);
  end;
end;

function TmaxBus.EnsureGuidLocked<t>(const aSettings: TTopicSettings; out aCreated: Boolean): TTypedTopic<t>;
var
  lObj: TmaxTopicBase;
begin
  aCreated := not fGuid.TryGetValue(aSettings.Guid, lObj);
  if aCreated then
  begin
    Result := TTypedTopic<t>.Create;
    try
      ConfigureTopic(Result, aSettings);
      fGuid.Add(aSettings.Guid, Result);
    except
      Result.Free;
      raise;
    end;
  end else begin
    Result := lObj as TTypedTopic<t>;
    Result.SetMetricName(aSettings.Metric);
  end;
end;

function TmaxBus.EnsureNamedTypedLocked<t>(const aSettings: TTopicSettings; out aCreated: Boolean): TTypedTopic<t>;
var
  lObj: TmaxTopicBase;
  lNamed: TNamedTopic;
  lTypeDict: TmaxTypeTopicDict;
begin
  if not fNamedTyped.TryGetValue(aSettings.Name, lTypeDict) then
  begin
    lTypeDict := TmaxTypeTopicDict.Create([doOwnsValues]);
    fNamedTyped.Add(aSettings.Name, lTypeDict);
  end;
  aCreated := not lTypeDict.TryGetValue(aSettings.Key, lObj);
  if aCreated then
  begin
    Result := TTypedTopic<t>.Create;
    try
      ConfigureTopic(Result, aSettings);
      // SetPolicyNamed releases the exact-name lock before updating this family.
      // Holding the payload lock here orders first insertion with that update.
      lNamed := FindNamedTopic(aSettings.Name);
      if (lNamed <> nil) and lNamed.HasExplicitPolicy then
        Result.SetPolicy(lNamed.GetPolicy);
      lTypeDict.Add(aSettings.Key, Result);
    except
      Result.Free;
      raise;
    end;
  end else begin
    Result := lObj as TTypedTopic<t>;
    if Result.MetricName = '' then
      Result.SetMetricName(aSettings.Metric);
  end;
end;

function TmaxBus.EnsureNamedLocked(const aSettings: TTopicSettings; out aCreated: Boolean): TNamedTopic;
var
  lObj: TmaxTopicBase;
begin
  aCreated := not fNamed.TryGetValue(aSettings.Name, lObj);
  if aCreated then
  begin
    Result := TNamedTopic.Create;
    try
      ConfigureTopic(Result, aSettings);
      fNamed.Add(aSettings.Name, Result);
    except
      Result.Free;
      raise;
    end;
  end else begin
    Result := lObj as TNamedTopic;
    Result.SetMetricName(aSettings.Metric);
  end;
end;

function TmaxBus.Subscribe<t>(const aHandler: TmaxProcOf<t>; aMode: TmaxDelivery): ImaxSubscription;
var
  lCreated: Boolean;
  lSettings: TTopicSettings;
  lTopic: TTypedTopic<t>;
begin
  lSettings := TopicSettings(TypeInfo(t));
  TMonitor.Enter(fTypedLock);
  try
    lTopic := EnsureTypedLocked<t>(lSettings, lCreated);
  finally
    TMonitor.Exit(fTypedLock);
  end;
  if lCreated then
    PublishMetricTypedTopic(lSettings.Key, lTopic);
  Result := SubscribeHandler<t>(lTopic, lSettings.Metric, aHandler, aMode, nil, True, True);
end;

function TmaxBus.SubscribeIn<t>(const aMailbox: ImaxMailbox; const aHandler: TmaxProcOf<t>): ImaxSubscription;
begin
  Result := SubscribeIn<t>(aMailbox, aHandler, nil);
end;

function TmaxBus.SubscribeIn<t>(const aMailbox: ImaxMailbox; const aHandler: TmaxProcOf<t>;
  const aMailboxCoalesceKeyOf: TmaxKeyFunc<t>): ImaxSubscription;
var
  lInternalMailbox: ImaxBusMailbox;
  lCreated: Boolean;
  lSettings: TTopicSettings;
  lTopic: TTypedTopic<t>;
begin
  lInternalMailbox := RequireMailbox(aMailbox);
  lSettings := TopicSettings(TypeInfo(t));
  TMonitor.Enter(fTypedLock);
  try
    lTopic := EnsureTypedLocked<t>(lSettings, lCreated);
  finally
    TMonitor.Exit(fTypedLock);
  end;
  if lCreated then
    PublishMetricTypedTopic(lSettings.Key, lTopic);
  Result := AttachMailbox<t>(lTopic, aMailbox, lInternalMailbox, aHandler, aMailboxCoalesceKeyOf);
end;

function TmaxBus.SubscribeTypedObjInternal<t>(const aHandler: TmaxObjProcOf<t>; aMode: TmaxDelivery;
  aTrackWeakTarget: boolean): ImaxSubscription;
var
  lCreated: Boolean;
  lSettings: TTopicSettings;
  lTopic: TTypedTopic<t>;
begin
  lSettings := TopicSettings(TypeInfo(t));
  TMonitor.Enter(fTypedLock);
  try
    lTopic := EnsureTypedLocked<t>(lSettings, lCreated);
  finally
    TMonitor.Exit(fTypedLock);
  end;
  if lCreated then
    PublishMetricTypedTopic(lSettings.Key, lTopic);
  Result := SubscribeObjectHandler<t>(lTopic, lSettings.Metric, aHandler, aMode, aTrackWeakTarget);
end;

function TmaxBus.Subscribe<t>(const aHandler: TmaxObjProcOf<t>; aMode: TmaxDelivery): ImaxSubscription;
begin
  Result := SubscribeTypedObjInternal<t>(aHandler, aMode, True);
end;

function TmaxBus.SubscribeStrong<t>(const aHandler: TmaxObjProcOf<t>; aMode: TmaxDelivery): ImaxSubscription;
begin
  Result := SubscribeTypedObjInternal<t>(aHandler, aMode, False);
end;

function TmaxBus.QueuePayload<t>(aTopic: TTypedTopic<t>; const aMetric: TmaxString;
  const aEvent: t; out aQueued: Boolean): Boolean;
var
  lAccepted, lMailbox: Boolean;
  lDiscarded: TArray<TmaxProc>;
  lPrevious: t;
  lStep: TmaxQueuedStep;
  lSubs: TArray<TTypedSubscriber<t>>;
begin
  lAccepted := True;
  lMailbox := False;
  lStep := Default(TmaxQueuedStep);
  TMonitor.Enter(aTopic);
  try
    Result := aTopic.AdmitQueuedItemLocked(lDiscarded);
    if Result then
    begin
      // A subscriber may have joined while we waited for space.
      lSubs := aTopic.fSubs;
      aTopic.CacheLocked(aEvent, lPrevious);
      aTopic.EnqueueAdmittedLocked(
        procedure
        begin
          DispatchTypedSubscribers<t>(aMetric, aTopic, lSubs, aEvent, True, lAccepted, lMailbox);
        end, lStep);
    end;
  finally
    TMonitor.Exit(aTopic);
  end;
  aTopic.FinishEnqueue(lStep);
  // A later drain owns its result. Only the inline owner may read these fields.
  if lStep.Claimed then
  begin
    Result := lAccepted;
    aQueued := lMailbox;
  end else
    aQueued := Result;
end;

function TmaxBus.DeliverPayload<t>(aTopic: TTypedTopic<t>; const aMetric: TmaxString; const aEvent: t;
  out aMailboxAccepted: Boolean): Boolean;
var
  lSubs: TArray<TTypedSubscriber<t>>;
  lEpoch: Int64;
  lOwner, lWindowUs: Integer;
  lSchedule: Boolean;
begin
  Result := True;
  aMailboxAccepted := False;
  if aTopic = nil then
    Exit;
  aTopic.AddPost;
  if aTopic.HasCoalesce then
  begin
    lSchedule := False;
    try
      if aTopic.SelectPending(aEvent, nil, True, lEpoch, lWindowUs, lSchedule) then
        Exit;
    finally
      if lSchedule then
        ScheduleTypedCoalesce<t>(aMetric, aTopic, lEpoch, lWindowUs);
    end;
  end;
  if aTopic.SnapshotAndTryBeginDirectDispatch(aEvent, lSubs, lOwner) then
  begin
    try
      DispatchTypedSubscribers<t>(aMetric, aTopic, lSubs, aEvent, True, Result, aMailboxAccepted);
    except
      on e: Exception do
      begin
        aTopic.DrainQueue(lOwner, e);
        raise;
      end;
    end;
    aTopic.DrainQueue(lOwner);
  end else if Length(lSubs) <> 0 then
    Result := QueuePayload<t>(aTopic, aMetric, aEvent, aMailboxAccepted);
end;

function TmaxBus.DescribePost<t>(aTopic: TTypedTopic<t>; const aAutoSubs: TArray<TmaxAutoBridgeSnapshot>): TPostStatus;
begin
  Result := Default(TPostStatus);
  DescribeAutoBridgeDispatch(aAutoSubs, Result.HasInline, Result.HasDeferred);
  if aTopic = nil then
    Exit;
  Result.HasLive := HasLiveTypedSubscribers<t>(aTopic);
  Result.Coalesced := aTopic.HasCoalesce;
end;

function TmaxBus.ClassifyPost(const aStatus: TPostStatus; aAccepted, aMailboxAccepted: Boolean): TmaxPostResult;
begin
  if not aAccepted then
    Exit(TmaxPostResult.Dropped);
  if aStatus.Coalesced then
    Exit(TmaxPostResult.Coalesced);
  if aMailboxAccepted then
    Exit(TmaxPostResult.Queued);
  if not (aStatus.HasLive or aStatus.HasInline) and aStatus.HasDeferred then
    Exit(TmaxPostResult.Queued);
  Result := TmaxPostResult.DispatchedInline;
end;

function TmaxBus.FindTypedTopic<t>(aKey: PTypeInfo; aUseCache: Boolean): TTypedTopic<t>;
var
  lObj: TmaxTopicBase;
begin
  Result := nil;
  TMonitor.Enter(fTypedLock);
  try
    if fTyped.TryGetValue(aKey, lObj) then
    begin
      Result := lObj as TTypedTopic<t>;
      if aUseCache then
        AtomicExchange(Pointer(fTypedHot[HotTopicSlot(aKey)]), Pointer(lObj));
    end;
  finally
    TMonitor.Exit(fTypedLock);
  end;
end;

function TmaxBus.PublishTypedPayload<t>(const aEvent: t;
      out aMailboxAccepted: Boolean): Boolean;
var
  lSettings: TTopicSettings;
  lTopic: TTypedTopic<t>;
  lMetric: TmaxString;
  lAttributed, lCreated: Boolean;
begin
  lTopic := FindTypedTopic<t>(TypeInfo(t), True);
  // The caller may have missed the topic because another type uses the same cache slot.
  SyncAttributed<t>(lTopic);
  if TryPostDirect<t>(lTopic, aEvent, Result, aMailboxAccepted) then
    Exit;
  if lTopic = nil then
  begin
    lAttributed := HasAttributed(tfTyped, TypeInfo(t), '', TGUID.Empty);
    lSettings := TopicSettings(TypeInfo(t));
    lMetric := lSettings.Metric;
    if lSettings.Sticky or lAttributed then
    begin
      TMonitor.Enter(fTypedLock);
      try
        lTopic := EnsureTypedLocked<t>(lSettings, lCreated);
      finally
        TMonitor.Exit(fTypedLock);
      end;
      if lCreated then
        PublishMetricTypedTopic(TypeInfo(t), lTopic);
    end;
  end else begin
    lMetric := lTopic.MetricName;
    if lMetric = '' then
    begin
      lMetric := TypeMetricName(TypeInfo(t));
      lTopic.SetMetricName(lMetric);
    end;
  end;
  SyncAttributed<t>(lTopic);
  Result := DeliverPayload<t>(lTopic, lMetric, aEvent, aMailboxAccepted);
end;

function TmaxBus.FindGuidTopic<t>(const aGuid: TGuid; aUseCache: Boolean): TTypedTopic<t>;
var
  lObj: TmaxTopicBase;
begin
  Result := nil;
  TMonitor.Enter(fGuidLock);
  try
    if fGuid.TryGetValue(aGuid, lObj) then
    begin
      Result := lObj as TTypedTopic<t>;
      if aUseCache then
        AtomicExchange(Pointer(fGuidHot[HotTopicSlot(TypeInfo(t))]), Pointer(lObj));
    end;
  finally
    TMonitor.Exit(fGuidLock);
  end;
end;

function TmaxBus.PublishGuidPayload<t>(const aEvent: t;
      out aMailboxAccepted: Boolean): Boolean;
var
  lGuid: TGuid;
  lSettings: TTopicSettings;
  lTopic: TTypedTopic<t>;
  lMetric: TmaxString;
  lAttributed, lCreated: Boolean;
begin
  lGuid := GuidForType(TypeInfo(t));
  lTopic := FindGuidTopic<t>(lGuid, True);
  SyncAttributed<t>(lTopic);
  if TryPostDirect<t>(lTopic, aEvent, Result, aMailboxAccepted) then
    Exit;
  if lTopic = nil then
  begin
    lAttributed := HasAttributed(tfGuid, TypeInfo(t), '', lGuid);
    lSettings := GuidSettings(TypeInfo(t));
    lMetric := lSettings.Metric;
    if lSettings.Sticky or lAttributed then
    begin
      TMonitor.Enter(fGuidLock);
      try
        lTopic := EnsureGuidLocked<t>(lSettings, lCreated);
      finally
        TMonitor.Exit(fGuidLock);
      end;
      if lCreated then
        PublishMetricGuidTopic(lGuid, lTopic);
    end;
  end else begin
    lMetric := lTopic.MetricName;
    if lMetric = '' then
    begin
      lMetric := GuidMetricName(lGuid);
      lTopic.SetMetricName(lMetric);
    end;
  end;
  SyncAttributed<t>(lTopic);
  Result := DeliverPayload<t>(lTopic, lMetric, aEvent, aMailboxAccepted);
end;

function TmaxBus.FindNamedTypedTopic<t>(const aName: TmaxString): TTypedTopic<t>;
var
  lTypeDict: TmaxTypeTopicDict;
  lObj: TmaxTopicBase;
begin
  Result := nil;
  TMonitor.Enter(fNamedTypedLock);
  try
    if fNamedTyped.TryGetValue(aName, lTypeDict) and lTypeDict.TryGetValue(TypeInfo(t), lObj) then
    begin
      Result := lObj as TTypedTopic<t>;
    end;
  finally
    TMonitor.Exit(fNamedTypedLock);
  end;
end;

function TmaxBus.PublishNamedTypedPayload<t>(const aName: TmaxString; const aEvent: t;
      out aMailboxAccepted: Boolean): Boolean;
var
  lSettings: TTopicSettings;
  lTopic: TTypedTopic<t>;
  lMetric: TmaxString;
  lAttributed, lCreated: Boolean;
begin
  aMailboxAccepted := False;
  lTopic := FindNamedTypedTopic<t>(aName);
  SyncAttributed<t>(lTopic);
  if TryPostDirect<t>(lTopic, aEvent, Result, aMailboxAccepted) then
    Exit;
  if lTopic <> nil then
  begin
    lMetric := lTopic.MetricName;
    if lMetric = '' then
    begin
      lMetric := NamedTypeMetricName(aName, TypeInfo(t));
      lTopic.SetMetricName(lMetric);
    end;
  end else begin
    lAttributed := HasAttributed(tfNamed, TypeInfo(t), aName, TGUID.Empty);
    lSettings := NamedSettings(aName, TypeInfo(t));
    lMetric := lSettings.Metric;
    if lSettings.Sticky or lAttributed then
    begin
      TMonitor.Enter(fNamedTypedLock);
      try
        lTopic := EnsureNamedTypedLocked<t>(lSettings, lCreated);
      finally
        TMonitor.Exit(fNamedTypedLock);
      end;
      if lCreated then
        PublishMetricNamedTypedTopic(aName, TypeInfo(t), lTopic);
    end;
  end;
  SyncAttributed<t>(lTopic);
  Result := DeliverPayload<t>(lTopic, lMetric, aEvent, aMailboxAccepted);
end;

// Handles plain Posting or Async topics. False leaves the post untouched for the general path.
function TmaxBus.TryPostDirect<t>(aTopic: TTypedTopic<t>; const aEvent: t;
  out aAccepted, aMailboxAccepted: Boolean): Boolean;
var
  lDelivered, lOwner: Integer;
  lFailure: EmaxDispatchError;
  lSubs: Pointer;
begin
  aMailboxAccepted := False;
  if (aTopic = nil) or (aTopic.fTypeKey <> TypeInfo(t)) or not aTopic.AllowsDirect(fAutoBridgeVersion) or
    Assigned(gDispatchTrace) or TmaxTopicBase.fSamplingEnabled then
    Exit(False);
  if aTopic.fHasDeferredFast <> 0 then
    Exit(TryPostAsyncOnly<t>(aTopic, aEvent, aAccepted));
  if not aTopic.TryClaim(lOwner) then
    Exit(False);
  // The claim keeps this array alive. Settings may have changed before we saw these subscribers.
  lSubs := Pointer(aTopic.fSubs);
  if not aTopic.AllowsDirect(fAutoBridgeVersion) then
  begin
    aTopic.ReleaseClaim(lOwner);
    Exit(False);
  end;
  lFailure := nil;
  try
    AtomicIncrement(aTopic.fPostsTotal.Value);
    // Clear may have ended our claim before we read the list. New subscribers then belong to the next owner.
    if (lOwner and not TmaxTopicBase.cStateFlags) <> aTopic.Epoch then
      lSubs := nil;
    aAccepted := lSubs = nil;
    // Another thread may have added a deferred subscriber since the first check. An empty list still accepts the post.
    if not aAccepted and (aTopic.fHasDeferredFast <> 0) then
      DispatchTypedSubscribers<t>(aTopic.fMetricName, aTopic, TArray<TTypedSubscriber<t>>(lSubs), aEvent, True,
        aAccepted, aMailboxAccepted)
    else if not aAccepted then
    begin
      lDelivered := InvokePosting<t>(aTopic.fMetricName, aTopic, TArray<TTypedSubscriber<t>>(lSubs), aEvent, True,
        lFailure);
      // Skipping dead or inactive subscribers is still a successful admission.
      aAccepted := True;
      if (lDelivered <> 0) and ((lOwner and not TmaxTopicBase.cStateFlags) = aTopic.Epoch) then
        AtomicIncrement(aTopic.fDeliveredTotal.Value, lDelivered);
      if lFailure <> nil then
        raise lFailure;
    end;
  except
    on e: Exception do
    begin
      aTopic.DrainQueue(lOwner, e);
      raise;
    end;
  end;
  aTopic.ReleaseClaim(lOwner);
  Result := True;
end;

function TmaxBus.TryPostAsyncOnly<t>(aTopic: TTypedTopic<t>; const aEvent: t; out aAccepted: Boolean): Boolean;
var
  i, lPost: Integer;
  lRunner: IAsyncRunner;
begin
  if not aTopic.fAsyncOnly then
    Exit(False);
  lPost := 0;
  Result := False;
  TmaxTopicBase.EnterBusy(aTopic);
  try
    // The subscribers and their settings must come from the same snapshot.
    if not aTopic.fAsyncOnly or not aTopic.AllowsDirect(fAutoBridgeVersion) or
      ((aTopic.fState and TmaxTopicBase.cStateFlags) <> 0) then
      Exit;
    for i := 0 to High(aTopic.fSubs) do
      if (aTopic.fSubs[i].StateObj.fActive <> 0) and aTopic.fSubs[i].Target.IsAlive then
      begin
        Result := True;
        Break;
      end;
    if not Result then
      Exit;
    AtomicIncrement(aTopic.fPostsTotal.Value);
    lRunner := AppendAsyncLocked<t>(aTopic.fMetricName, aTopic, aTopic.fSubs, aEvent, lPost);
  finally
    TMonitor.Exit(aTopic);
  end;
  aAccepted := True;
  if lRunner <> nil then
    lRunner.Submit(lPost);
end;

procedure TmaxBus.Post<t>(const aEvent: t);
var
  lAccepted, lMailboxAccepted: Boolean;
begin
  if not TryPostDirect<t>(TTypedTopic<t>(fTypedHot[HotTopicSlot(TypeInfo(t))]), aEvent, lAccepted, lMailboxAccepted) then
    PublishTypedPayload<t>(aEvent, lMailboxAccepted);
end;

function TmaxBus.TryPostTypedWithMailboxOutcome<t>(const aEvent: t; out aMailboxAccepted: Boolean): Boolean;
begin
  aMailboxAccepted := False;
  if not TryPostDirect<t>(TTypedTopic<t>(fTypedHot[HotTopicSlot(TypeInfo(t))]), aEvent, Result, aMailboxAccepted) then
    Result := PublishTypedPayload<t>(aEvent, aMailboxAccepted);
end;

function TmaxBus.TryPost<t>(const aEvent: t): boolean;
var
  lMailboxAccepted: Boolean;
begin
  Result := TryPostTypedWithMailboxOutcome<t>(aEvent, lMailboxAccepted);
end;

function TmaxBus.PostResult<t>(const aEvent: t): TmaxPostResult;
var
  lAutoSubs: TArray<TmaxAutoBridgeSnapshot>;
  lTopic: TTypedTopic<t>;
  lStatus: TPostStatus;
  lAccepted, lMailboxAccepted: Boolean;
  lVersion: Integer;
begin
  lAutoSubs := MatchAttributed(tfTyped, TypeInfo(t), '', TGUID.Empty, lVersion);
  lTopic := FindTypedTopic<t>(TypeInfo(t), False);
  if (lTopic = nil) and (Length(lAutoSubs) = 0) then
  begin
    fConfigLock.BeginRead;
    try
      if not (fStickyTypes.ContainsKey(TypeInfo(t))) then
        Exit(TmaxPostResult.NoTopic);
    finally
      fConfigLock.EndRead;
    end;
  end;
  lStatus := DescribePost<t>(lTopic, lAutoSubs);
  lAccepted := TryPostTypedWithMailboxOutcome<t>(aEvent, lMailboxAccepted);
  Result := ClassifyPost(lStatus, lAccepted, lMailboxAccepted);
end;

function TmaxBus.PostDelayed<t>(const aEvent: t; aDelayMs: Cardinal): ImaxDelayedPost;
var
  lEvent: t;
begin
  lEvent := aEvent;
  Result := ScheduleDelayedPost(
    TypeMetricName(TypeInfo(t)),
    procedure
    begin
      Post<t>(lEvent);
    end,
    aDelayMs);
end;

procedure TmaxBus.PostMany<t>(const aEvents: array of t);
var
  lIdx: integer;
  lErrors: TmaxExceptionList;
  lDetails: TArray<TmaxDispatchErrorDetail>;
begin
  lErrors := nil;
  lDetails := nil;
  for lIdx := Low(aEvents) to High(aEvents) do
    try
      Post<t>(aEvents[lIdx]);
    except
      on e: EmaxDispatchError do
        MergeDispatchError(e, lErrors, lDetails);
      on e: Exception do
      begin
        if lErrors = nil then
          raise;
        RaiseBulkFailure(e, lErrors, lDetails);
      end;
    end;
  if lErrors <> nil then
    raise EmaxDispatchError.Create(lErrors, lDetails);
end;

function TmaxBus.SubscribeNamed(const aName: TmaxString; const aHandler: TmaxProc; aMode: TmaxDelivery): ImaxSubscription;
var
  lRegistration: TNamedRegistration;
begin
  Result := PrepareNamed(aName, aHandler, aMode, nil, lRegistration);
  PublishNamedSubscription(lRegistration);
end;

function TmaxBus.PrepareNamed(const aName: TmaxString; const aHandler: TmaxProc; aMode: TmaxDelivery;
  aTarget: TObject; out aRegistration: TNamedRegistration): ImaxSubscription;
var
  lCreated: Boolean;
  lSettings: TTopicSettings;
  lTopic: TNamedTopic;
begin
  lSettings := NamedSettings(aName, nil);
  TMonitor.Enter(fNamedLock);
  try
    lTopic := EnsureNamedLocked(lSettings, lCreated);
  finally
    TMonitor.Exit(fNamedLock);
  end;
  if lCreated then
    PublishMetricNamedTopic(lSettings.Name, lTopic);
  aRegistration.Topic := lTopic;
  aRegistration.Subscriber := lTopic.PrepareSubscriber(aHandler, aMode, nil, nil, aTarget);
  Result := TmaxNamedSubscription.Create(lTopic, aRegistration.Subscriber.Token, aRegistration.Subscriber.State);
end;

procedure TmaxBus.PublishNamedSubscription(const aRegistration: TNamedRegistration);
var
  lDispatch: TNamedDispatch;
  lReplay: Boolean;
  lStep: TmaxQueuedStep;
  lSub: TNamedSubscriber;
  lTopic: TNamedTopic;
begin
  lTopic := aRegistration.Topic;
  lSub := aRegistration.Subscriber;
  TMonitor.Enter(lTopic);
  try
    if not lSub.State.IsActive then
      Exit;
    lTopic.PublishLocked(lSub);
    lReplay := lTopic.HasCached;
    if lReplay and (lSub.MailboxInternal = nil) then
      lTopic.EnqueueLocked(
        procedure
        begin
          if lSub.State.IsActive then
            DispatchSubscriber(lTopic.MetricName, lSub.Mode,
              NamedHandler(lTopic, lSub, TmaxDispatchSubscriberKind.Exact, -1), nil, lTopic);
        end, lStep);
  finally
    TMonitor.Exit(lTopic);
  end;
  if not lReplay then
    Exit;
  if lSub.MailboxInternal = nil then
    lTopic.FinishDetachedStep(lStep)
  else
  begin
    lDispatch := Default(TNamedDispatch);
    lDispatch.Topic := lTopic;
    try
      PostNamedMailbox(lDispatch, lSub);
    except
      on e: Exception do
      begin
        lTopic.AddException(lTopic.Epoch);
        TmaxTopicBase.ReportAsyncError(lTopic.MetricName, e);
      end;
    end;
  end;
end;

function TmaxBus.SubscribeNamedIn(const aName: TmaxString; const aMailbox: ImaxMailbox;
  const aHandler: TmaxProc): ImaxSubscription;
var
  lInternal: ImaxBusMailbox;
  lRegistration: TNamedRegistration;
begin
  lInternal := RequireMailbox(aMailbox);
  Result := PrepareNamed(aName, aHandler, Posting, nil, lRegistration);
  lRegistration.Subscriber.Mailbox := aMailbox;
  lRegistration.Subscriber.MailboxInternal := lInternal;
  PublishNamedSubscription(lRegistration);
end;

function TmaxBus.SubscribeNamedWildcard(const aPattern: TmaxString; const aHandler: TmaxProc; aMode: TmaxDelivery): ImaxSubscription;
var
  lPrefix: TmaxString;
  lToken: TmaxSubscriptionToken;
  lState: ImaxSubscriptionState;
begin
  lPrefix := '';
  if not TryParseWildcardPattern(aPattern, lPrefix) then
    raise EmaxInvalidSubscription.CreateFmt('Invalid wildcard pattern: %s', [aPattern]);
  lToken := AddNamedWildcard(aPattern, lPrefix, aHandler, aMode, lState);
  Result := TmaxNamedWildcardSubscription.Create(Self, lToken, lState);
end;

function TmaxBus.FindNamedTopic(const aName: TmaxString): TNamedTopic;
var
  lObj: TmaxTopicBase;
begin
  TMonitor.Enter(fNamedLock);
  try
    if fNamed.TryGetValue(aName, lObj) then
      Result := lObj as TNamedTopic
    else
      Result := nil;
  finally
    TMonitor.Exit(fNamedLock);
  end;
end;

function TmaxBus.ResolveNamedPost(const aName: TmaxString; aHasWildcard: Boolean): TNamedTopic;
var
  lSettings: TTopicSettings;
  lCreated: Boolean;
begin
  Result := FindNamedTopic(aName);
  if Result <> nil then
    Exit;
  lSettings := NamedSettings(aName, nil);
  if not (lSettings.Sticky or aHasWildcard) then
    Exit;
  TMonitor.Enter(fNamedLock);
  try
    Result := EnsureNamedLocked(lSettings, lCreated);
  finally
    TMonitor.Exit(fNamedLock);
  end;
  if lCreated then
    PublishMetricNamedTopic(aName, Result);
end;

procedure TmaxBus.PostNamedMailbox(var aDispatch: TNamedDispatch; const aSub: TNamedSubscriber);
var
  lItem: ImaxMailboxWorkItem;
  lGeneration: Int64;
begin
  lGeneration := CurrentMailboxGeneration;
  if TInterlocked.CompareExchange(fMailboxClearActive, 0, 0) <> 0 then
  begin
    aDispatch.MailboxRejected := True;
    aDispatch.Topic.AddDropped;
    Exit;
  end;
  if not aSub.State.IsActive then
    Exit;
  if not aSub.Target.IsAlive then
  begin
    aDispatch.Topic.RemoveByToken(aSub.Token);
    Exit;
  end;
  lItem := TMailboxNamedDispatchItem.Create(Self, lGeneration, aDispatch.Topic, aSub.Handler, aSub.Token, aSub.State);
  if not aSub.MailboxInternal.TryPostItem(lItem) then
  begin
    if not aSub.State.IsActive then
      Exit;
    aDispatch.MailboxRejected := True;
    aDispatch.Topic.AddDropped;
    Exit;
  end;
  aDispatch.Accepted := True;
  aDispatch.MailboxAccepted := True;
  if (TInterlocked.CompareExchange(fMailboxClearActive, 0, 0) <> 0) or (CurrentMailboxGeneration <> lGeneration) then
    aSub.MailboxInternal.PurgeOwner(Self, CurrentMailboxGeneration);
end;

function TmaxBus.InvokeNamedSubscriber(aTopic: TNamedTopic; const aSub: TNamedSubscriber;
  aKind: TmaxDispatchSubscriberKind; aIndex: Integer): Boolean;
var
  lEpoch: Integer;
  lFrame: TmaxInvocation;
  lTrace: TInvokeTrace;
begin
  Result := False;
  lEpoch := aTopic.Epoch;
  if not aSub.State.TryEnter(lFrame) then
    Exit;
  try
    try
      if (aKind = TmaxDispatchSubscriberKind.Exact) and not aSub.Target.IsAlive then
      begin
        aTopic.RemoveByToken(aSub.Token);
        Exit;
      end;
      lTrace.Start(aTopic.MetricName, aSub.Mode, aSub.Token, aIndex);
      aSub.Handler();
      lTrace.Finish;
      Result := True;
      aTopic.AddDelivered(lEpoch, 1);
    except
      on e: Exception do
      begin
        lTrace.Finish(e);
        aTopic.AddException(lEpoch);
        if not ((e is EAccessViolation) or (e is EInvalidPointer)) then
          raise;
        if aKind = TmaxDispatchSubscriberKind.Wildcard then
          RemoveNamedWildcardByToken(aSub.Token)
        else
          aTopic.RemoveByToken(aSub.Token);
      end;
    end;
  finally
    aSub.State.Leave;
  end;
end;

procedure TmaxBus.DispatchNamedSubscriber(var aDispatch: TNamedDispatch; const aSub: TNamedSubscriber;
      aKind: TmaxDispatchSubscriberKind; aIndex: Integer);
begin
  if not aSub.State.IsActive then
    Exit;
  if (aKind = TmaxDispatchSubscriberKind.Exact) and not aSub.Target.IsAlive then
  begin
    aDispatch.Topic.RemoveByToken(aSub.Token);
    Exit;
  end;
  try
    if aSub.MailboxInternal <> nil then
      PostNamedMailbox(aDispatch, aSub)
    else if aSub.Mode = Posting then
    begin
      if InvokeNamedSubscriber(aDispatch.Topic, aSub, aKind, aIndex) then
        aDispatch.Accepted := True;
    end else begin
      aDispatch.Accepted := True;
      DispatchSubscriber(aDispatch.Metric, aSub.Mode, NamedHandler(aDispatch.Topic, aSub, aKind, aIndex), nil);
    end;
  except
    on e: Exception do
    begin
      if (e is EmaxMainThreadRequired) and (aDispatch.Errors = nil) then
      begin
        EmaxMainThreadRequired(e).fDetail := DispatchErrorDetail(aDispatch.Metric, aSub.Mode, aSub.Token,
          aKind, aIndex, e);
        raise;
      end;
      if aSub.MailboxInternal <> nil then
        aDispatch.Topic.AddException(aDispatch.Topic.Epoch);
      AddDispatchError(DispatchErrorDetail(aDispatch.Metric, aSub.Mode, aSub.Token, aKind, aIndex, e),
        aDispatch.Errors, aDispatch.Details);
      if e is EmaxMainThreadRequired then
        raise EmaxDispatchError.Create(aDispatch.Errors, aDispatch.Details);
    end;
  end;
end;

procedure TmaxBus.DispatchNamedSnapshot(var aDispatch: TNamedDispatch; const aSubs: TArray<TNamedSubscriber>;
      const aWildcards: TArray<TNamedWildcardSubscriber>);
var
  i: Integer;
  lSub: TNamedSubscriber;
begin
  for i := 0 to High(aSubs) do
    DispatchNamedSubscriber(aDispatch, aSubs[i], TmaxDispatchSubscriberKind.Exact, i);
  lSub := Default(TNamedSubscriber);
  for i := 0 to High(aWildcards) do
  begin
    lSub.Handler := aWildcards[i].Handler;
    lSub.Mode := aWildcards[i].Mode;
    lSub.Token := aWildcards[i].Token;
    lSub.State := aWildcards[i].State;
    DispatchNamedSubscriber(aDispatch, lSub, TmaxDispatchSubscriberKind.Wildcard, i);
  end;
  if aDispatch.Errors <> nil then
    raise EmaxDispatchError.Create(aDispatch.Errors, aDispatch.Details);
end;

function TmaxBus.PublishNamed(const aName: TmaxString): TmaxPostResult;
var
  lDispatch: TNamedDispatch;
  lSubs: TArray<TNamedSubscriber>;
  lWildcards: TArray<TNamedWildcardSubscriber>;
  lDiscarded: TArray<TmaxProc>;
  lStep: TmaxQueuedStep;
begin
  lWildcards := SnapshotNamedWildcardMatches(aName);
  lDispatch := Default(TNamedDispatch);
  lDispatch.Topic := ResolveNamedPost(aName, Length(lWildcards) <> 0);
  if lDispatch.Topic = nil then
    Exit(TmaxPostResult.NoTopic);
  lDispatch.Metric := lDispatch.Topic.MetricName;
  if lDispatch.Metric = '' then
  begin
    lDispatch.Metric := NamedMetricName(aName);
    lDispatch.Topic.SetMetricName(lDispatch.Metric);
  end;
  lDispatch.Topic.AddPost;
  lStep := Default(TmaxQueuedStep);
  TMonitor.Enter(lDispatch.Topic);
  try
    if (Length(lDispatch.Topic.fSubs) = 0) and (Length(lWildcards) = 0) then
    begin
      if lDispatch.Topic.fSticky then
        lDispatch.Topic.fHasLast := True;
      Exit(TmaxPostResult.DispatchedInline);
    end;
    if not lDispatch.Topic.AdmitQueuedItemLocked(lDiscarded) then
      Exit(TmaxPostResult.Dropped);
    lSubs := lDispatch.Topic.CacheAndSnapshot;
    lDispatch.Topic.EnqueueAdmittedLocked(
      procedure
      begin
        DispatchNamedSnapshot(lDispatch, lSubs, lWildcards);
      end, lStep);
  finally
    TMonitor.Exit(lDispatch.Topic);
  end;
  lDispatch.Topic.FinishEnqueue(lStep);
  if not lStep.Claimed then
    Exit(TmaxPostResult.Queued);
  if lDispatch.MailboxRejected and not lDispatch.Accepted then
    Exit(TmaxPostResult.Dropped);
  if lDispatch.MailboxAccepted then
    Exit(TmaxPostResult.Queued);
  Result := TmaxPostResult.DispatchedInline;
end;

procedure TmaxBus.PostNamed(const aName: TmaxString);
begin
  PublishNamed(aName);
end;

function TmaxBus.TryPostNamed(const aName: TmaxString): boolean;
begin
  Result := PublishNamed(aName) <> TmaxPostResult.Dropped;
end;

function TmaxBus.PostResultNamed(const aName: TmaxString): TmaxPostResult;
begin
  Result := PublishNamed(aName);
end;

function TmaxBus.PostDelayedNamed(const aName: TmaxString; aDelayMs: Cardinal): ImaxDelayedPost;
var
  lName: TmaxString;
begin
  lName := aName;
  Result := ScheduleDelayedPost(
    NamedMetricName(lName),
    procedure
    begin
      PostNamed(lName);
    end,
    aDelayMs);
end;

function TmaxBus.SubscribeNamedOf<t>(const aName: TmaxString; const aHandler: TmaxProcOf<t>; aMode: TmaxDelivery): ImaxSubscription;
var
  lCreated: Boolean;
  lSettings: TTopicSettings;
  lTopic: TTypedTopic<t>;
begin
  lSettings := NamedSettings(aName, TypeInfo(t));
  TMonitor.Enter(fNamedTypedLock);
  try
    lTopic := EnsureNamedTypedLocked<t>(lSettings, lCreated);
  finally
    TMonitor.Exit(fNamedTypedLock);
  end;
  if lCreated then
    PublishMetricNamedTypedTopic(lSettings.Name, lSettings.Key, lTopic);
  Result := SubscribeHandler<t>(lTopic, lSettings.Metric, aHandler, aMode, nil, True, True);
end;

function TmaxBus.SubscribeNamedOfIn<t>(const aName: TmaxString; const aMailbox: ImaxMailbox;
  const aHandler: TmaxProcOf<t>): ImaxSubscription;
begin
  Result := SubscribeNamedOfIn<t>(aName, aMailbox, aHandler, nil);
end;

function TmaxBus.SubscribeNamedOfIn<t>(const aName: TmaxString; const aMailbox: ImaxMailbox;
  const aHandler: TmaxProcOf<t>; const aMailboxCoalesceKeyOf: TmaxKeyFunc<t>): ImaxSubscription;
var
  lInternalMailbox: ImaxBusMailbox;
  lCreated: Boolean;
  lSettings: TTopicSettings;
  lTopic: TTypedTopic<t>;
begin
  lInternalMailbox := RequireMailbox(aMailbox);
  lSettings := NamedSettings(aName, TypeInfo(t));
  TMonitor.Enter(fNamedTypedLock);
  try
    lTopic := EnsureNamedTypedLocked<t>(lSettings, lCreated);
  finally
    TMonitor.Exit(fNamedTypedLock);
  end;
  if lCreated then
    PublishMetricNamedTypedTopic(lSettings.Name, lSettings.Key, lTopic);
  Result := AttachMailbox<t>(lTopic, aMailbox, lInternalMailbox, aHandler, aMailboxCoalesceKeyOf);
end;

function TmaxBus.SubscribeNamedOfObjInternal<t>(const aName: TmaxString; const aHandler: TmaxObjProcOf<t>;
  aMode: TmaxDelivery; aTrackWeakTarget: boolean): ImaxSubscription;
var
  lCreated: Boolean;
  lSettings: TTopicSettings;
  lTopic: TTypedTopic<t>;
begin
  lSettings := NamedSettings(aName, TypeInfo(t));
  TMonitor.Enter(fNamedTypedLock);
  try
    lTopic := EnsureNamedTypedLocked<t>(lSettings, lCreated);
  finally
    TMonitor.Exit(fNamedTypedLock);
  end;
  if lCreated then
    PublishMetricNamedTypedTopic(lSettings.Name, lSettings.Key, lTopic);
  Result := SubscribeObjectHandler<t>(lTopic, lSettings.Metric, aHandler, aMode, aTrackWeakTarget);
end;

function TmaxBus.SubscribeNamedOf<t>(const aName: TmaxString; const aHandler: TmaxObjProcOf<t>;
  aMode: TmaxDelivery): ImaxSubscription;
begin
  Result := SubscribeNamedOfObjInternal<t>(aName, aHandler, aMode, True);
end;

function TmaxBus.SubscribeNamedOfStrong<t>(const aName: TmaxString; const aHandler: TmaxObjProcOf<t>;
  aMode: TmaxDelivery): ImaxSubscription;
begin
  Result := SubscribeNamedOfObjInternal<t>(aName, aHandler, aMode, False);
end;

procedure TmaxBus.PostNamedOf<t>(const aName: TmaxString; const aEvent: t);
var
  lMailboxAccepted: Boolean;
begin
  PublishNamedTypedPayload<t>(aName, aEvent, lMailboxAccepted);
end;

function TmaxBus.TryPostNamedOfWithMailboxOutcome<t>(const aName: TmaxString; const aEvent: t;
  out aMailboxAccepted: Boolean): Boolean;
begin
  Result := PublishNamedTypedPayload<t>(aName, aEvent, aMailboxAccepted);
end;

function TmaxBus.TryPostNamedOf<t>(const aName: TmaxString; const aEvent: t): boolean;
var
  lMailboxAccepted: Boolean;
begin
  Result := TryPostNamedOfWithMailboxOutcome<t>(aName, aEvent, lMailboxAccepted);
end;

function TmaxBus.PostResultNamedOf<t>(const aName: TmaxString; const aEvent: t): TmaxPostResult;
var
  lAutoSubs: TArray<TmaxAutoBridgeSnapshot>;
  lTopic: TTypedTopic<t>;
  lStatus: TPostStatus;
  lAccepted, lMailboxAccepted: Boolean;
  lVersion: Integer;
begin
  lAutoSubs := MatchAttributed(tfNamed, TypeInfo(t), aName, TGUID.Empty, lVersion);
  lTopic := FindNamedTypedTopic<t>(aName);
  if (lTopic = nil) and (Length(lAutoSubs) = 0) then
  begin
    fConfigLock.BeginRead;
    try
      if not (fStickyNames.ContainsKey(aName) or fStickyTypes.ContainsKey(TypeInfo(t))) then
        Exit(TmaxPostResult.NoTopic);
    finally
      fConfigLock.EndRead;
    end;
  end;
  lStatus := DescribePost<t>(lTopic, lAutoSubs);
  lAccepted := TryPostNamedOfWithMailboxOutcome<t>(aName, aEvent, lMailboxAccepted);
  Result := ClassifyPost(lStatus, lAccepted, lMailboxAccepted);
end;

function TmaxBus.PostDelayedNamedOf<t>(const aName: TmaxString; const aEvent: t; aDelayMs: Cardinal): ImaxDelayedPost;
var
  lName: TmaxString;
  lEvent: t;
begin
  lName := aName;
  lEvent := aEvent;
  Result := ScheduleDelayedPost(
    NamedTypeMetricName(lName, TypeInfo(t)),
    procedure
    begin
      PostNamedOf<t>(lName, lEvent);
    end,
    aDelayMs);
end;

procedure TmaxBus.PostManyNamedOf<t>(const aName: TmaxString; const aEvents: array of t);
var
  lIdx: integer;
  lErrors: TmaxExceptionList;
  lDetails: TArray<TmaxDispatchErrorDetail>;
begin
  lErrors := nil;
  lDetails := nil;
  for lIdx := Low(aEvents) to High(aEvents) do
    try
      PostNamedOf<t>(aName, aEvents[lIdx]);
    except
      on e: EmaxDispatchError do
        MergeDispatchError(e, lErrors, lDetails);
      on e: Exception do
      begin
        if lErrors = nil then
          raise;
        RaiseBulkFailure(e, lErrors, lDetails);
      end;
    end;
  if lErrors <> nil then
    raise EmaxDispatchError.Create(lErrors, lDetails);
end;

function TmaxBus.SubscribeGuidOfIn<t>(const aMailbox: ImaxMailbox; const aHandler: TmaxProcOf<t>): ImaxSubscription;
begin
  Result := SubscribeGuidOfIn<t>(aMailbox, aHandler, nil);
end;

function TmaxBus.SubscribeGuidOfIn<t>(const aMailbox: ImaxMailbox; const aHandler: TmaxProcOf<t>;
  const aMailboxCoalesceKeyOf: TmaxKeyFunc<t>): ImaxSubscription;
var
  lInternalMailbox: ImaxBusMailbox;
  lCreated: Boolean;
  lSettings: TTopicSettings;
  lTopic: TTypedTopic<t>;
begin
  lInternalMailbox := RequireMailbox(aMailbox);
  lSettings := GuidSettings(TypeInfo(t));
  TMonitor.Enter(fGuidLock);
  try
    lTopic := EnsureGuidLocked<t>(lSettings, lCreated);
  finally
    TMonitor.Exit(fGuidLock);
  end;
  if lCreated then
    PublishMetricGuidTopic(lSettings.Guid, lTopic);
  Result := AttachMailbox<t>(lTopic, aMailbox, lInternalMailbox, aHandler, aMailboxCoalesceKeyOf);
end;

function TmaxBus.SubscribeGuidOf<t>(const aHandler: TmaxProcOf<t>; aMode: TmaxDelivery): ImaxSubscription;
var
  lCreated: Boolean;
  lSettings: TTopicSettings;
  lTopic: TTypedTopic<t>;
begin
  lSettings := GuidSettings(TypeInfo(t));
  TMonitor.Enter(fGuidLock);
  try
    lTopic := EnsureGuidLocked<t>(lSettings, lCreated);
  finally
    TMonitor.Exit(fGuidLock);
  end;
  if lCreated then
    PublishMetricGuidTopic(lSettings.Guid, lTopic);
  Result := SubscribeHandler<t>(lTopic, lSettings.Metric, aHandler, aMode, nil, True, True);
end;

function TmaxBus.SubscribeGuidOfObjInternal<t>(const aHandler: TmaxObjProcOf<t>; aMode: TmaxDelivery;
  aTrackWeakTarget: boolean): ImaxSubscription;
var
  lCreated: Boolean;
  lSettings: TTopicSettings;
  lTopic: TTypedTopic<t>;
begin
  lSettings := GuidSettings(TypeInfo(t));
  TMonitor.Enter(fGuidLock);
  try
    lTopic := EnsureGuidLocked<t>(lSettings, lCreated);
  finally
    TMonitor.Exit(fGuidLock);
  end;
  if lCreated then
    PublishMetricGuidTopic(lSettings.Guid, lTopic);
  Result := SubscribeObjectHandler<t>(lTopic, lSettings.Metric, aHandler, aMode, aTrackWeakTarget);
end;

function TmaxBus.SubscribeGuidOf<t>(const aHandler: TmaxObjProcOf<t>; aMode: TmaxDelivery): ImaxSubscription;
begin
  Result := SubscribeGuidOfObjInternal<t>(aHandler, aMode, True);
end;

function TmaxBus.SubscribeGuidOfStrong<t>(const aHandler: TmaxObjProcOf<t>; aMode: TmaxDelivery): ImaxSubscription;
begin
  Result := SubscribeGuidOfObjInternal<t>(aHandler, aMode, False);
end;

procedure TmaxBus.PostGuidOf<t>(const aEvent: t);
var
  lAccepted, lMailboxAccepted: Boolean;
begin
  if not TryPostDirect<t>(TTypedTopic<t>(fGuidHot[HotTopicSlot(TypeInfo(t))]), aEvent, lAccepted, lMailboxAccepted) then
    PublishGuidPayload<t>(aEvent, lMailboxAccepted);
end;

function TmaxBus.TryPostGuidOfWithMailboxOutcome<t>(const aEvent: t; out aMailboxAccepted: Boolean): Boolean;
begin
  aMailboxAccepted := False;
  if not TryPostDirect<t>(TTypedTopic<t>(fGuidHot[HotTopicSlot(TypeInfo(t))]), aEvent, Result, aMailboxAccepted) then
    Result := PublishGuidPayload<t>(aEvent, aMailboxAccepted);
end;

function TmaxBus.TryPostGuidOf<t>(const aEvent: t): boolean;
var
  lMailboxAccepted: Boolean;
begin
  Result := TryPostGuidOfWithMailboxOutcome<t>(aEvent, lMailboxAccepted);
end;

function TmaxBus.PostResultGuidOf<t>(const aEvent: t): TmaxPostResult;
var
  lGuid: TGuid;
  lAutoSubs: TArray<TmaxAutoBridgeSnapshot>;
  lTopic: TTypedTopic<t>;
  lStatus: TPostStatus;
  lAccepted, lMailboxAccepted: Boolean;
  lVersion: Integer;
begin
  lGuid := GuidForType(TypeInfo(t));
  lAutoSubs := MatchAttributed(tfGuid, TypeInfo(t), '', lGuid, lVersion);
  lTopic := FindGuidTopic<t>(lGuid, False);
  if (lTopic = nil) and (Length(lAutoSubs) = 0) then
  begin
    fConfigLock.BeginRead;
    try
      if not (fStickyTypes.ContainsKey(TypeInfo(t))) then
        Exit(TmaxPostResult.NoTopic);
    finally
      fConfigLock.EndRead;
    end;
  end;
  lStatus := DescribePost<t>(lTopic, lAutoSubs);
  lAccepted := TryPostGuidOfWithMailboxOutcome<t>(aEvent, lMailboxAccepted);
  Result := ClassifyPost(lStatus, lAccepted, lMailboxAccepted);
end;

function TmaxBus.PostDelayedGuidOf<t>(const aEvent: t; aDelayMs: Cardinal): ImaxDelayedPost;
var
  lEvent: t;
begin
  lEvent := aEvent;
  Result := ScheduleDelayedPost(
    GuidMetricName(GuidForType(TypeInfo(t))),
    procedure
    begin
      PostGuidOf<t>(lEvent);
    end,
    aDelayMs);
end;

procedure TmaxBus.PostManyGuidOf<t>(const aEvents: array of t);
var
  lIdx: integer;
  lErrors: TmaxExceptionList;
  lDetails: TArray<TmaxDispatchErrorDetail>;
begin
  lErrors := nil;
  lDetails := nil;
  for lIdx := Low(aEvents) to High(aEvents) do
    try
      PostGuidOf<t>(aEvents[lIdx]);
    except
      on e: EmaxDispatchError do
        MergeDispatchError(e, lErrors, lDetails);
      on e: Exception do
      begin
        if lErrors = nil then
          raise;
        RaiseBulkFailure(e, lErrors, lDetails);
      end;
    end;
  if lErrors <> nil then
    raise EmaxDispatchError.Create(lErrors, lDetails);
end;

procedure TmaxBus.RefreshSettings(aTopic: TmaxTopicBase; aIncludePolicy: Boolean);
var
  lSticky: Boolean;
  lPreset: TmaxQueuePreset;
  lVersion: Integer;
begin
  repeat
    fConfigLock.BeginRead;
    try
      lVersion := fSettingsVersion;
      lSticky := (aTopic.fTypeKey <> nil) and fStickyTypes.ContainsKey(aTopic.fTypeKey);
      if aTopic.fFamily = tfNamed then
        lSticky := lSticky or fStickyNames.ContainsKey(aTopic.fNameKey);
      lPreset := TmaxQueuePreset.Unspecified;
      if aIncludePolicy then
        case aTopic.fFamily of
          tfTyped: fPresetTypes.TryGetValue(aTopic.fTypeKey, lPreset);
          tfGuid: fPresetGuids.TryGetValue(GuidForType(aTopic.fTypeKey), lPreset);
          tfNamed: lPreset := ResolveNamedOfPreset(fPresetNames, fPresetTypes, aTopic.fNameKey, aTopic.fTypeKey);
        end;
    finally
      fConfigLock.EndRead;
    end;
    // Releasing the old payload may itself change configuration.
    aTopic.SetSticky(lSticky);
    if aIncludePolicy then
      aTopic.SetPolicyImplicit(PolicyForPreset(lPreset));
  until TInterlocked.CompareExchange(fSettingsVersion, 0, 0) = lVersion;
end;

procedure TmaxBus.EnableSticky<t>(aEnable: Boolean);
var
  lKey: PTypeInfo;
  lTopic: TmaxTopicBase;
  lPair: TPair<string, TmaxTypeTopicDict>;
  lMatches: TArray<TmaxTopicBase>;
  lCount, i: Integer;
begin
  lKey := TypeInfo(t);
  fConfigLock.BeginWrite;
  try
    if aEnable then
      fStickyTypes.AddOrSetValue(lKey, True)
    else
      fStickyTypes.Remove(lKey);
    TInterlocked.Increment(fSettingsVersion);
  finally
    fConfigLock.EndWrite;
  end;

  lTopic := FindTypedTopic<t>(lKey, False);
  if lTopic <> nil then
    RefreshSettings(lTopic, False);

  TMonitor.Enter(fNamedTypedLock);
  try
    SetLength(lMatches, fNamedTyped.Count);
    lCount := 0;
    for lPair in fNamedTyped do
      if lPair.Value.TryGetValue(lKey, lTopic) then
      begin
        lMatches[lCount] := lTopic;
        Inc(lCount);
      end;
  finally
    TMonitor.Exit(fNamedTypedLock);
  end;
  for i := 0 to lCount - 1 do
    RefreshSettings(lMatches[i], False);

  if lKey.Kind = tkInterface then
  begin
    TMonitor.Enter(fGuidLock);
    try
      fGuid.TryGetValue(GuidForType(lKey), lTopic);
    finally
      TMonitor.Exit(fGuidLock);
    end;
    if (lTopic <> nil) and (lTopic.fTypeKey = lKey) then
      RefreshSettings(lTopic, False);
  end;
end;

procedure TmaxBus.EnableStickyNamed(const aName: string; aEnable: Boolean);
var
  lTopic: TmaxTopicBase;
  lTypeDict: TmaxTypeTopicDict;
  lMatches: TArray<TmaxTopicBase>;
begin
  fConfigLock.BeginWrite;
  try
    if aEnable then
      fStickyNames.AddOrSetValue(aName, True)
    else
      fStickyNames.Remove(aName);
    TInterlocked.Increment(fSettingsVersion);
  finally
    fConfigLock.EndWrite;
  end;

  lTopic := FindNamedTopic(aName);
  if lTopic <> nil then
    RefreshSettings(lTopic, False);

  TMonitor.Enter(fNamedTypedLock);
  try
    if fNamedTyped.TryGetValue(aName, lTypeDict) then
      lMatches := lTypeDict.Values.ToArray;
  finally
    TMonitor.Exit(fNamedTypedLock);
  end;
  for lTopic in lMatches do
    RefreshSettings(lTopic, False);
end;

procedure TmaxBus.EnableCoalesceOf<t>(const aKeyOf: TmaxKeyFunc<t>; aWindowUs: integer);
var
  lCreated: Boolean;
  lSettings: TTopicSettings;
  lTopic: TTypedTopic<t>;
begin
  lSettings := TopicSettings(TypeInfo(t));
  TMonitor.Enter(fTypedLock);
  try
    lTopic := EnsureTypedLocked<t>(lSettings, lCreated);
  finally
    TMonitor.Exit(fTypedLock);
  end;
  PublishMetricTypedTopic(lSettings.Key, lTopic);
  lTopic.SetCoalesce(aKeyOf, aWindowUs);
end;

procedure TmaxBus.EnableCoalesceNamedOf<t>(const aName: string; const aKeyOf: TmaxKeyFunc<t>; aWindowUs: integer);
var
  lCreated: Boolean;
  lSettings: TTopicSettings;
  lTopic: TTypedTopic<t>;
begin
  lSettings := NamedSettings(aName, TypeInfo(t));
  TMonitor.Enter(fNamedTypedLock);
  try
    lTopic := EnsureNamedTypedLocked<t>(lSettings, lCreated);
  finally
    TMonitor.Exit(fNamedTypedLock);
  end;
  PublishMetricNamedTypedTopic(lSettings.Name, lSettings.Key, lTopic);
  lTopic.SetCoalesce(aKeyOf, aWindowUs);
end;

procedure TmaxBus.EnableCoalesceGuidOf<t>(const aKeyOf: TmaxKeyFunc<t>; aWindowUs: integer);
var
  lCreated: Boolean;
  lSettings: TTopicSettings;
  lTopic: TTypedTopic<t>;
begin
  lSettings := GuidSettings(TypeInfo(t));
  TMonitor.Enter(fGuidLock);
  try
    lTopic := EnsureGuidLocked<t>(lSettings, lCreated);
  finally
    TMonitor.Exit(fGuidLock);
  end;
  PublishMetricGuidTopic(lSettings.Guid, lTopic);
  lTopic.SetCoalesce(aKeyOf, aWindowUs);
end;

function TmaxBus.SnapshotNamedTypedTopics: TArray<TmaxTopicBase>;
var
  lKvName:  TPair<TmaxString, TmaxTypeTopicDict>;
  lKvInner: TPair<PTypeInfo, TmaxTopicBase>;
  lIdx: integer;
  lCount: integer;
begin
  TMonitor.Enter(fNamedTypedLock);
  try
    lCount := 0;
    for lKvName in fNamedTyped do
      Inc(lCount, lKvName.Value.Count);
    SetLength(Result, lCount);
    lIdx := 0;
    for lKvName in fNamedTyped do
      for lKvInner in lKvName.Value do
      begin
        Result[lIdx] := lKvInner.Value;
        Inc(lIdx);
      end;
  finally
    TMonitor.Exit(fNamedTypedLock);
  end;
end;

procedure TmaxBus.ResetTopics;
var
  lTopics: TArray<TmaxTopicBase>;

  procedure ResetSnapshot;
  var
    lTopic: TmaxTopicBase;
  begin
    for lTopic in lTopics do
    begin
      lTopic.ResetTopic;
      RefreshSettings(lTopic, True);
    end;
  end;

begin
  // Topics remain owned by the bus.
  // Payload finalizers may reenter any family, even from a second thread.
  TMonitor.Enter(fTypedLock);
  try
    lTopics := fTyped.Values.ToArray;
  finally
    TMonitor.Exit(fTypedLock);
  end;
  ResetSnapshot;
  TMonitor.Enter(fNamedLock);
  try
    lTopics := fNamed.Values.ToArray;
  finally
    TMonitor.Exit(fNamedLock);
  end;
  ResetSnapshot;
  lTopics := SnapshotNamedTypedTopics;
  ResetSnapshot;
  TMonitor.Enter(fGuidLock);
  try
    lTopics := fGuid.Values.ToArray;
  finally
    TMonitor.Exit(fGuidLock);
  end;
  ResetSnapshot;
end;

procedure TmaxBus.ResetNamedWildcardTopics;
var
  i: Integer;
  lRemoved: TArray<TNamedWildcardSubscriber>;
begin
  TMonitor.Enter(fNamedWildcardLock);
  try
    lRemoved := fNamedWildcardSubs;
    for i := 0 to High(lRemoved) do
      lRemoved[i].State.Deactivate;
    fNamedWildcardSubs := nil;
  finally
    TMonitor.Exit(fNamedWildcardLock);
  end;
  lRemoved := nil;
end;

procedure TmaxBus.UnsubscribeAllFor(const aTarget: TObject);
var
  lTopics: TArray<TmaxTopicBase>;
  lTopic: TmaxTopicBase;
begin
  if aTarget = nil then
    Exit;

  TMonitor.Enter(fTypedLock);
  try
    lTopics := fTyped.Values.ToArray;
  finally
    TMonitor.Exit(fTypedLock);
  end;
  for lTopic in lTopics do
    lTopic.RemoveByTarget(aTarget);

  TMonitor.Enter(fNamedLock);
  try
    lTopics := fNamed.Values.ToArray;
  finally
    TMonitor.Exit(fNamedLock);
  end;
  for lTopic in lTopics do
    lTopic.RemoveByTarget(aTarget);
  lTopics := SnapshotNamedTypedTopics;
  for lTopic in lTopics do
    lTopic.RemoveByTarget(aTarget);

  TMonitor.Enter(fGuidLock);
  try
    lTopics := fGuid.Values.ToArray;
  finally
    TMonitor.Exit(fGuidLock);
  end;
  for lTopic in lTopics do
    lTopic.RemoveByTarget(aTarget);
  AutoUnsubscribeInstance(aTarget);
end;

procedure TmaxBus.Clear;
var
  lAutoKeys: TArray<TObject>;
  lMailboxes: TArray<ImaxBusMailbox>;
  lMailbox: ImaxBusMailbox;
  lMailboxGeneration: Int64;
  lKey: TObject;
begin
  TInterlocked.Increment(fDelayedPostEpoch);
  TInterlocked.Increment(fMailboxClearActive);
  try
    // Mailbox generation lets Clear purge queued mailbox work that belongs to an older bus state.
    lMailboxGeneration := TInterlocked.Increment(fMailboxGeneration);
    lMailboxes := SnapshotMailboxes;
    TMonitor.Enter(fAutoSubsLock);
    try
      lAutoKeys := fAutoSubs.Keys.ToArray;
    finally
      TMonitor.Exit(fAutoSubsLock);
    end;
    for lKey in lAutoKeys do
      AutoUnsubscribeInstance(lKey);

    ResetTopics;
    ResetNamedWildcardTopics;
    // Deactivate before waking posters. A cleared item cannot take a slot after the purge.
    for lMailbox in lMailboxes do
      lMailbox.PurgeOwner(Self, lMailboxGeneration);
  finally
    TInterlocked.Decrement(fMailboxClearActive);
  end;
end;

procedure TmaxBus.SetPolicyFor<t>(const aPolicy: TmaxQueuePolicy);
var
  lSettings: TTopicSettings;
  lTopic: TTypedTopic<t>;
  lCreated: Boolean;
begin
  lSettings := TopicSettings(TypeInfo(t));
  TMonitor.Enter(fTypedLock);
  try
    lTopic := EnsureTypedLocked<t>(lSettings, lCreated);
  finally
    TMonitor.Exit(fTypedLock);
  end;
  if lCreated then
    PublishMetricTypedTopic(lSettings.Key, lTopic);
  lTopic.SetPolicy(aPolicy);
end;

procedure TmaxBus.SetPolicyNamed(const aName: string; const aPolicy: TmaxQueuePolicy);
var
  lSettings: TTopicSettings;
  lTopic: TNamedTopic;
  lCreated: Boolean;
  lTypeDict: TmaxTypeTopicDict;
  lKvInner: TPair<PTypeInfo, TmaxTopicBase>;
begin
  lSettings := NamedSettings(aName, nil);
  TMonitor.Enter(fNamedLock);
  try
    lTopic := EnsureNamedLocked(lSettings, lCreated);
  finally
    TMonitor.Exit(fNamedLock);
  end;
  if lCreated then
    PublishMetricNamedTopic(lSettings.Name, lTopic);
  TMonitor.Enter(fNamedTypedLock);
  try
    lTopic.SetPolicy(aPolicy);
    if fNamedTyped.TryGetValue(lSettings.Name, lTypeDict) then
      for lKvInner in lTypeDict do
      begin
        lKvInner.Value.SetMetricName(NamedTypeMetricName(lSettings.Name, lKvInner.Key));
        lKvInner.Value.SetPolicy(aPolicy);
      end;
  finally
    TMonitor.Exit(fNamedTypedLock);
  end;
end;

procedure TmaxBus.SetPolicyGuidOf<t>(const aPolicy: TmaxQueuePolicy);
var
  lSettings: TTopicSettings;
  lTopic: TTypedTopic<t>;
  lCreated: Boolean;
begin
  lSettings := GuidSettings(TypeInfo(t));
  TMonitor.Enter(fGuidLock);
  try
    lTopic := EnsureGuidLocked<t>(lSettings, lCreated);
  finally
    TMonitor.Exit(fGuidLock);
  end;
  if lCreated then
    PublishMetricGuidTopic(lSettings.Guid, lTopic);
  lTopic.SetPolicy(aPolicy);
end;

function TmaxBus.GetPolicyFor<t>: TmaxQueuePolicy;
var
  lKey: PTypeInfo;
  lObj: TmaxTopicBase;
  lFound: boolean;
  lPreset: TmaxQueuePreset;
begin
  lKey := TypeInfo(t);
  TMonitor.Enter(fTypedLock);
  try
    lFound := fTyped.TryGetValue(lKey, lObj);
  finally
    TMonitor.Exit(fTypedLock);
  end;
  if lFound then
    Result := lObj.GetPolicy
  else
  begin
    Result := PolicyForPreset(TmaxQueuePreset.Unspecified);
    fConfigLock.BeginWrite;
    try
      lPreset := TmaxQueuePreset.Unspecified;
      if fPresetTypes.TryGetValue(lKey, lPreset) and (lPreset <> TmaxQueuePreset.Unspecified) then
        Result := PolicyForPreset(lPreset);
    finally
      fConfigLock.EndWrite;
    end;
  end;
end;

function TmaxBus.GetPolicyNamed(const aName: string): TmaxQueuePolicy;
var
  lTopic: TmaxTopicBase;
  lNameKey: TmaxString;
  lFound: boolean;
  lPreset: TmaxQueuePreset;
begin
  lNameKey := aName;
  TMonitor.Enter(fNamedLock);
  try
    lFound := fNamed.TryGetValue(lNameKey, lTopic);
  finally
    TMonitor.Exit(fNamedLock);
  end;
  if lFound then
    Result := lTopic.GetPolicy
  else
  begin
    Result := PolicyForPreset(TmaxQueuePreset.Unspecified);
    fConfigLock.BeginWrite;
    try
      lPreset := TmaxQueuePreset.Unspecified;
      if fPresetNames.TryGetValue(lNameKey, lPreset) and (lPreset <> TmaxQueuePreset.Unspecified) then
        Result := PolicyForPreset(lPreset);
    finally
      fConfigLock.EndWrite;
    end;
  end;
end;

function TmaxBus.GetPolicyGuidOf<t>: TmaxQueuePolicy;
var
  lGuid: TGuid;
  lObj: TmaxTopicBase;
  lFound: boolean;
  lTypeKey: PTypeInfo;
  lPreset: TmaxQueuePreset;
begin
  lTypeKey := TypeInfo(t);
  lGuid := GuidForType(lTypeKey);
  TMonitor.Enter(fGuidLock);
  try
    lFound := fGuid.TryGetValue(lGuid, lObj);
  finally
    TMonitor.Exit(fGuidLock);
  end;
  if lFound then
    Result := lObj.GetPolicy
  else
  begin
    Result := PolicyForPreset(TmaxQueuePreset.Unspecified);
    fConfigLock.BeginWrite;
    try
      lPreset := TmaxQueuePreset.Unspecified;
      if fPresetGuids.TryGetValue(lGuid, lPreset) and (lPreset <> TmaxQueuePreset.Unspecified) then
        Result := PolicyForPreset(lPreset);
    finally
      fConfigLock.EndWrite;
    end;
  end;
end;

function TmaxBus.GetStatsFor<t>: TmaxTopicStats;
var
  lKey: PTypeInfo;
  lIndex: ImaxMetricsIndex;
begin
  lKey := TypeInfo(t);
  fMetricsLock.BeginRead;
  try
    lIndex := fMetricsIndex;
  finally
    fMetricsLock.EndRead;
  end;
  Result := lIndex.GetStatsForType(lKey);
end;

function TmaxBus.GetStatsGuidOf<t>: TmaxTopicStats;
var
  lGuid: TGuid;
  lTypeKey: PTypeInfo;
  lIndex: ImaxMetricsIndex;
begin
  lTypeKey := TypeInfo(t);
  lGuid := GuidForType(lTypeKey);
  fMetricsLock.BeginRead;
  try
    lIndex := fMetricsIndex;
  finally
    fMetricsLock.EndRead;
  end;
  Result := lIndex.GetStatsGuid(lGuid);
end;

function TmaxBus.GetStatsNamed(const aName: string): TmaxTopicStats;
var
  lNameKey: TmaxString;
  lIndex: ImaxMetricsIndex;
begin
  lNameKey := aName;
  fMetricsLock.BeginRead;
  try
    lIndex := fMetricsIndex;
  finally
    fMetricsLock.EndRead;
  end;
  Result := lIndex.GetStatsNamed(lNameKey);
end;

function TmaxBus.GetTotals: TmaxTopicStats;
var
  lIndex: ImaxMetricsIndex;
begin
  fMetricsLock.BeginRead;
  try
    lIndex := fMetricsIndex;
  finally
    fMetricsLock.EndRead;
  end;
  Result := lIndex.GetTotals;
end;

function TmaxBus.GetSelf: TObject;
begin
  Result := self;
end;

function maxBusObj: TmaxBus;
var
  lBus: ImaxBus;
  lImpl: ImaxBusImpl;
begin
  lBus := maxBus;
  if not Supports(lBus, ImaxBusImpl, lImpl) then
    raise Exception.Create(SInvalidBusImplementation);
  Result := TmaxBus(lImpl.GetSelf);
end;

function maxBusObj(const aIntf: IInterface): TmaxBus;
var
  lImpl: ImaxBusImpl;
begin
  if not Supports(aIntf, ImaxBusImpl, lImpl) then
    raise Exception.Create(SInvalidBusImplementation);
  Result := TmaxBus(lImpl.GetSelf);
end;

initialization
  gTopicNames := TFastCaseAwareComparer.OrdinalIgnoreCase;
  gBusLock := TmaxMonitorObject.Create;
  gAsyncLock := TmaxMonitorObject.Create;
  maxSetMetricSampleInterval(1000);
  gDelphiWeakRegistry := TDelphiWeakRegistry.Create;

finalization
  gBus := nil;
  FreeAndNil(gAsyncLock);
  FreeAndNil(gBusLock);
  FreeAndNil(gDelphiWeakRegistry);

end.
