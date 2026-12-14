import SwiftUI
import Combine
import WebKit
import AVFoundation

@main struct QuietGramApp: App {
    var body: some Scene { WindowGroup { RootView() } }
}

// Share a single verified, off-main-thread decode between the feed, trials and insights.
@MainActor
enum CreatorCache {
    private static var pending:Task<CreatorIndex?,Never>?
    static func read() async -> CreatorIndex? {
        if let pending {return await pending.value}
        let task=Task.detached(priority:.userInitiated){CreatorIndex.load()}
        pending=task
        let result=await task.value
        if result==nil {pending=nil}
        return result
    }
    static func reset(){pending=nil}
}

// Refresh visible screens on foreground return without recreating the selected tab.
struct ForegroundRefresh:ViewModifier {
    let interval:TimeInterval
    let enabled:Bool
    let action:()->Void
    @Environment(\.scenePhase) private var phase
    @State private var last=Date()
    func body(content:Content)->some View{
        content.task(id:phase == .active && enabled){
            guard phase == .active && enabled else{return}
            while !Task.isCancelled{
                let wait=max(0,min(interval,interval-Date().timeIntervalSince(last)))
                do{try await Task.sleep(nanoseconds:UInt64(wait*1e9))}catch{return}
                guard !Task.isCancelled,phase == .active,enabled else{return}
                last=Date();action()
            }
        }
    }
}

@MainActor enum ProfileSummary {
    static let changed=Notification.Name("QuietGram.creatorViews")
    private static var value:String?
    private static var day:Date?
    private static var lastSync=Date.distantPast
    private static var running=false
    private static var confirmedAt=Date.distantPast
    private static var owner:String?
    private static var reportReference=Date()
    private static var pending:(token:String,days:Int,end:Date,task:Task<ReelDelivery.Insights,Error>)?
    static func fetch(_ report:DailyReport,account:MetaIdentity,days:Int)async throws->ReelDelivery.Insights {
        let now=Date(),end=DailyReport.end(now)
        if let pending,pending.token==account.token,pending.days==days,pending.end==end {
            return try await pending.task.value
        }
        let task=Task {
            let client=ReelDelivery(account)
            defer{client.session.finishTasksAndInvalidate()}
            return try await client.insights(for:report,days:days,now:now)
        }
        pending=(account.token,days,end,task)
        defer {if pending?.task==task {pending=nil}}
        return try await task.value
    }
    static func synchronize()async{
        let now=Date(),end=DailyReport.end(now)
        guard !running,!MetaIdentity.needsRenewal,let account=MetaIdentity.read() else{return}
        if day==end,owner==account.account,now.timeIntervalSince(confirmedAt)<290 {return}
        if DailyReport.end(lastSync)==end,now.timeIntervalSince(lastSync)<15 {return}
        running=true;defer{running=false}
        lastSync=now
        if day != end || now.timeIntervalSince(confirmedAt)>=300 {
            value=nil;NotificationCenter.default.post(name:changed,object:nil)
        }
        guard var report=await Task.detached(priority:.utility,operation:{DailyReport.cached(account:account.account)}).value,
              let result=try? await fetch(report,account:account,days:30),
              result.end==end,end==DailyReport.end(),MetaIdentity.read()?.token==account.token else{return}
        if !result.rows.isEmpty {try? report.commit(result.rows)}
        if let views=result.period["views"] {publish(views,at:result.received,reference:result.reference,account:account.account)}
    }
    static func publish(_ views:String,at stamp:Date,reference:Date,account:String){
        guard DailyReport.end(stamp)==DailyReport.end(),stamp>=confirmedAt,!views.isEmpty,views.count<32 else{return}
        confirmedAt=stamp
        guard views != value || day != DailyReport.end() || owner != account || DailyReport.end(reportReference) != DailyReport.end(reference) else{return}
        reportReference=reference
        day=DailyReport.end();value=views;owner=account
        NotificationCenter.default.post(name:changed,object:nil)
    }
    static func current() async ->String {
        guard day==DailyReport.end(),Date().timeIntervalSince(confirmedAt)<310,
              !MetaIdentity.needsRenewal,let account=MetaIdentity.read(),owner==account.account,let value else{return ""}
        return value+" views · "+DailyReport.label(days:30,now:reportReference)
    }

}

final class Browser: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    private static let guardSource = Bundle.main.url(forResource:"Guard",withExtension:"js").flatMap {try? String(contentsOf:$0,encoding:.utf8)}
    private let started=ProcessInfo.processInfo.systemUptime
    private var timed=false
    @Published private(set) var firstCover:UIImage?
    private var homeAttached=false
    @MainActor func prepareFirstFrame() async {
        guard !secondary,!signingIn,!homeAttached,loading == .home,
              let index=await CreatorCache.read(),let clip=index.firstHome,
              !Task.isCancelled,!homeAttached,!signingIn,loading == .home,
              let url=MovieLinks.url(clip.code) else{return}
        MovieLinks.prepare(clip.code,url:url)
    }
    var savedFeed:(name:String,items:[PersonalPost],date:Date)?
    func dockReady(){
        if surface == .home && !homeAttached {homeAttached=true}
        if loading == .home { reveal() }
        if !timed {
            timed=true
            print("QG timing dock \(dock?.selected?.rawValue ?? "other") \(Int((ProcessInfo.processInfo.systemUptime-started)*1000)) ms")
        }
    }
    let web: WKWebView
    @Published var showInsights = false
    @Published var showSettings = false
    @Published var detail:ReelRef?
    @Published var ownClip:ReelRef?
    private var clipTask:Task<Void,Never>?
    func identifyClip(_ ref:ReelRef?) {
        if ownClip==ref && ref != nil{return}
        clipTask?.cancel();ownClip=nil
        guard let ref else{return}
        clipTask=Task { @MainActor [weak self] in
            guard let index=await CreatorCache.read(),!Task.isCancelled,
                  let self,ReelRef(url:self.web.url)==ref,index.items.contains(where:{$0.code==ref.code}) else{return}
            self.ownClip=ref
        }
    }
    @Published var showTrials=false
    @Published var showHighlight=false
    @Published var composeReel=false
    @Published var activityInbox:ActivityRoute?
    @Published var galleryFirst=false
    @Published var studioOpen=false
    @Published var metaSetup=false
    private var checkedProfile:String?
    @MainActor func checkMeta(for name:String)async{
        guard name==Route.creator,checkedProfile != name,!signingIn,surface == .home else{return}
        checkedProfile=name
        let restored=await MovieLinks.restore()
        guard !signingIn,checkedProfile==name,!restored else{return}
        let identity=await Task.detached(priority:.utility){MetaIdentity.read()}.value
        guard MetaLink.policy(owner:name,hasIdentity:identity != nil,skipped:UserDefaults.standard.bool(forKey:MetaIdentity.onboarding),expired:MetaIdentity.needsRenewal),
              !Task.isCancelled,!signingIn,surface == .home,dock != nil,!studioOpen,!showInsights,!showTrials,!composeReel,activityInbox==nil,storyRequest==nil else{return}
        metaSetup=true
    }
    @Published var surface:PersonalSurface?
    @Published var fullSearch=false
    @Published private(set) var keepsSearch=false
    let reselect=PassthroughSubject<DockItem,Never>()
    @Published var ownProfile=false
    @Published var ownReels=false
    @Published var trialEntry=false
    // Render the private thumbnail in UIKit. No local image bytes are exposed to web content.
    private var trialPreview:UIView?
    private var trialFrame:CGRect?
    private var previewTask:Task<Void,Never>?
    func clearPreview(){
        previewTask?.cancel();previewTask=nil
        trialPreview?.removeFromSuperview();trialPreview=nil;trialFrame=nil
    }
    func preview(_ values:[String]){
        let v=values.compactMap{Double($0)}
        guard ownReels,!signingIn,trialEntry,v.count==5,v.allSatisfy({$0.isFinite}),
              v[4]>240,v[4]<1400,v[0]>=0,v[0]<v[4]*0.1,v[1]>=0,v[1]<5000,
              (0.29...0.36).contains(v[2]/v[4]),(1.25...1.95).contains(v[3]/v[2]) else{clearPreview();return}
        let scale=web.bounds.width/CGFloat(v[4])
        let rect=CGRect(x:v[0],y:v[1],width:v[2],height:v[3]).applying(.init(scaleX:scale,y:scale))
        trialFrame=rect
        if let tile=trialPreview {tile.frame=rect;return}
        guard previewTask==nil else{return}
        previewTask=Task { @MainActor [weak self] in
            guard let index=await CreatorCache.read(),let self,!Task.isCancelled,
                  let data=index.items.filter({$0.inTrials && $0.cover != nil}).max(by:{$0.posted<$1.posted})?.cover,
                  let photo=CoverPool.image(data) else{return}
            let account=try? await self.web.evaluateJavaScript("window.quietTarget?.('profile')?.[1]") as? String
            guard !Task.isCancelled,self.ownReels,self.trialEntry,!self.signingIn,
                  let account,DockItem.profile.destination(account)?.lastPathComponent.lowercased()==Route.creator,
                  let frame=self.trialFrame else{return}
            let tile=UIView(frame:frame)
            tile.isUserInteractionEnabled=false
            tile.accessibilityElementsHidden=true
            tile.clipsToBounds=true
            tile.backgroundColor = .black
            let image=UIImageView(image:photo)
            image.contentMode = .scaleAspectFill
            image.alpha=0.63
            let label=UILabel()
            label.text="Trial reels";label.textAlignment = .center;label.textColor = .white
            label.font = .systemFont(ofSize:14,weight:.semibold)
            for child in [image as UIView,label as UIView]{
                child.frame=tile.bounds;child.autoresizingMask=[.flexibleWidth,.flexibleHeight]
                tile.addSubview(child)
            }
            self.web.scrollView.addSubview(tile)
            self.trialPreview=tile
        }
    }
    func openTrials(){
        guard ownProfile,!signingIn,!viewingReel else{return}
        web.evaluateJavaScript("window.quietTarget?.('profile')?.[1]") { [weak self] result,_ in
            guard let self,self.ownProfile,let path=result as? String,
                  DockItem.profile.destination(path)?.lastPathComponent.lowercased()==Route.creator else{return}
            self.showTrials=true
        }
    }
    @Published var viewingReel = false
    @Published var storyRequest: StoryRequest?
    private var panel: StoryPanel?
    func armStoryPanel(_ mode: String) {
        guard #available(iOS 18.4,*), !signingIn, !viewingReel, storyRequest == nil,
              StoryGate.permitted(web.url), web.window != nil else { return }
        if panel == nil {
            panel = StoryPanel(owner:self)
            web.uiDelegate = panel
        }
        guard let panel else { return }
        panel.arm(mode)
        #if DEBUG
        print("QuietGram upload entry: " + mode)
        #endif
    }
    func releasePanel() {
        web.uiDelegate = self
        panel = nil
    }
    private let pull = UIRefreshControl()
    @Published var failure: String?
    @Published var external: URL?
    @Published private(set) var loading:LoadLayout?
    var firstLoad:Bool {loading != nil}
    private var presentationCheck:Task<Void,Never>?
    private func reveal(){
        presentationCheck?.cancel()
        presentationCheck=nil
        loading=nil
        if firstCover != nil {firstCover=nil}
    }
    // A committed document may still contain just Instagram's launch logo.
    // Check only layout state, never message text or account contents.
    private func waitForContent(_ url:URL?) {
        reveal()
        guard let layout=LoadLayout(url) else{return}
        loading=layout
        let script = #"""
        const visible=n=>!!n && n.getBoundingClientRect().height>0 && getComputedStyle(n).visibility!=='hidden';
        const any=s=>Array.from(document.querySelectorAll(s)).some(visible);
        if(any('form input[type="password"],[role="dialog"],dialog[open],main [role="alert"]'))return true;
        const path=location.pathname.toLowerCase();
        if(path==='/'){
          if(document.querySelector('a[href^="/accounts/login"],input[type="password"]'))return false;
          const me=document.querySelector('nav a[href="/quietgram_example/"] img,[role="navigation"] a[href="/quietgram_example/"] img,footer a[href="/quietgram_example/"] img');
          return me ? 'owner':false;
        }
        if(path.startsWith('/direct/'))return any('main [role="listitem"],main [role="row"],main a[href*="/direct/t/"],main [contenteditable="true"],main textarea,main input[type="search"],main img, [role="main"] [role="grid"]');
        if(/\/reels?\/[^/]+/.test(path))return any('video[poster],main video,article video');
        if(/\/p\//.test(path))return any('article img,article video,main time');
        return any('main header img,main a[href*="/followers"],main a[href*="/following"],main a[href*="/p/"] img,main a[href*="/reel/"] img,main [role="tablist"],main h1,main h2,[role="main"] header img');
        """#
        presentationCheck=Task { @MainActor [weak self] in
            for i in 0..<36 {
                try? await Task.sleep(nanoseconds:i<8 ? 60_000_000:180_000_000)
                guard let self,!Task.isCancelled else{return}
                guard self.web.url?.path==url?.path,!self.signingIn else{self.reveal();return}
                if (layout == .home && self.dock != nil) || self.failure != nil {self.reveal();return}
                guard self.web.window != nil else{continue}
                let rendered=try? await self.web.evaluateJavaScript("(()=>{"+script+"})()")
                guard !Task.isCancelled else{return}
                if layout == .home,rendered as? String=="owner",self.firstCover==nil,
                   let index=await CreatorCache.read(),!Task.isCancelled,
                   let first=index.firstHome,MovieLinks.url(first.code) != nil,
                   let data=first.cover,self.loading == .home {
                    self.firstCover=CoverPool.image(data)
                }
                if (rendered as? Bool)==true || (i>=16 && self.dock != nil && !self.web.isLoading) {
                    self.reveal();return
                }
            }
            if !Task.isCancelled {self?.reveal()}
        }
    }

    @Published var signingIn = false
    @Published var blockedSignIn = false
    private var state = Route.page
    private var observations: [NSKeyValueObservation] = []
    private var returning = false
    @Published var dock: DockState?
    @Published var pendingDock: DockState?
    private var dockGeneration=UUID()
    func showWhileLoading(_ state: DockState) {
        pendingDock=state
        let generation=UUID()
        dockGeneration=generation
        DispatchQueue.main.asyncAfter(deadline:.now()+7) { [weak self] in
            if self?.dockGeneration==generation {self?.pendingDock=nil}
        }
    }
    var onLogin: (() -> Void)?
    let secondary: Bool
    private let ready: Bool
    init(start: URL = Route.home, secondary: Bool = false) {
        self.secondary = secondary
        let relay = DockRelay()
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.addScriptMessageHandler(relay, contentWorld: .page, name: "quietDock")
        cfg.allowsInlineMediaPlayback = true
        cfg.websiteDataStore = .default()
        let script=Self.guardSource
        ready = script != nil
        if let source = script {
            cfg.userContentController.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        web = WKWebView(frame: .zero, configuration: cfg)
        super.init()
        loading=LoadLayout(start)
        if PersonalSurface(start) == .search {surface = .search;keepsSearch=true}
        web.isOpaque=false
        web.backgroundColor = .systemBackground
        web.scrollView.backgroundColor = .systemBackground
        relay.owner = self
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.allowsLinkPreview = false
        web.scrollView.showsVerticalScrollIndicator = false
        web.scrollView.showsHorizontalScrollIndicator = false
        web.scrollView.alwaysBounceVertical = true
        web.scrollView.keyboardDismissMode = .interactive
        pull.addTarget(self, action: #selector(pullToRefresh), for: .valueChanged)
        web.scrollView.refreshControl = pull
        web.scrollView.contentInsetAdjustmentBehavior = .never
        observations = [
            web.observe(\.url, options: [.new]) { [weak self] view,_ in MainActor.assumeIsolated {self?.sync(view.url)} },
        ]
        load(start)
    }
    func tap(_ key: DockItem) {
        web.evaluateJavaScript("window.quietSelect?.('\(key.rawValue)')") { [weak self] value,_ in
            if value as? Bool != true {
                self?.dock = nil
                self?.web.evaluateJavaScript("window.quietRelease?.()", completionHandler:nil)
            }
        }
    }
    @MainActor private func sync(_ url: URL?) {
        guard let url else { return }
        if !StoryGate.permitted(url) {
            if panel != nil { releasePanel() }
            storyRequest?.finish(nil)
            storyRequest=nil
        }
        let next = Route(url)
        guard next != .external else { return }
        if !state.permits(next) {
            guard !returning else { return }
            returning = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.web.url == url { self.load(Route.home) }
                self.returning = false
            }
            return
        }
        identifyClip(ReelRef(url:url))
        surface=PersonalSurface(url)
        if surface != .home && homeAttached {homeAttached=false}
        if surface == .search {keepsSearch=true}
        if surface == .home || Route.isSignIn(url) || url.path.hasPrefix("/accounts/") {keepsSearch=false}
        ownProfile=Route.isCreator(url)
        ownReels=ownProfile && url.path.lowercased().hasSuffix("/reels")
        if !ownReels {clearPreview()}
        if !ownProfile {showTrials=false;showHighlight=false}
        state = next
        if case .reel = next { viewingReel = true } else { viewingReel = false }
        web.scrollView.isScrollEnabled = !viewingReel
        let path = url.path.lowercased()
        signingIn = Route.isSignIn(url)
        if signingIn || path.hasPrefix("/accounts/logout") {savedFeed=nil;MovieLinks.reset();checkedProfile=nil;metaSetup=false;reveal();onLogin?()}
        if surface == .search {reveal()}
        if signingIn || viewingReel || ["/stories/", "/direct/t/", "/create/", "/accounts/"].contains(where: path.hasPrefix) {
            dock = nil
            pendingDock = nil
        }
        if !signingIn { blockedSignIn = false }
        web.allowsBackForwardNavigationGestures = !signingIn
        let refreshable = !signingIn && !viewingReel && !["/direct/t/","/stories/","/accounts/","/challenge/","/create/"].contains(where: path.hasPrefix)
        pull.isEnabled = refreshable
        if !refreshable { pull.endRefreshing() }
    }
    func load(_ url: URL) {
        guard ready else { failure = "חסר רכיב הסינון. יש להתקין מחדש את האפליקציה."; return }
        guard state.permits(Route(url)) else { return }
        failure = nil
        var request=URLRequest(url:url)
        if (url==Route.home || Route.isCreator(url)),url.query==nil {
            request.url=url.appending(queryItems:[URLQueryItem(name:"hl",value:"en")])
        }
        web.load(request)
    }
    func back() {
        failure = nil
        if let item = web.backForwardList.backList.reversed().first(where: { Route($0.url) == .page }) {
            web.go(to: item)
        } else { load(Route.home) }
    }
    @objc private func pullToRefresh() {
        guard pull.isEnabled, !web.isLoading, !viewingReel else { pull.endRefreshing(); return }
        refresh()
    }
    func refresh() {
        failure = nil
        if web.url == nil { load(Route.home) } else { web.reload() }
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        let destination = Route(url)
        if ReelRef.report(url),let ref=ReelRef(url:webView.url),!signingIn{
            decisionHandler(.cancel);detail=ref;return
        }
        if destination == .page, !signingIn, !viewingReel,
           ["/accounts/insights","/insights","/professional_dashboard"].contains(url.path) {
            decisionHandler(.cancel);showInsights=true;return
        }
        if !state.permits(destination) {
            decisionHandler(.cancel)
            if destination == .external && signingIn {
                blockedSignIn = true
            } else if destination == .external && action.navigationType == .linkActivated && url.scheme == "https" {
                external = url
            }
            return
        }
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            webView.load(action.request)
        } else { decisionHandler(.allow) }
    }
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let ok = !response.isForMainFrame || response.response.url.map { state.permits(Route($0)) } == true
        if !ok && signingIn { blockedSignIn = true }
        decisionHandler(ok ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        dock = nil
        homeAttached=false
        waitForContent(webView.url)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pull.endRefreshing()
        failure = nil
        sync(webView.url)
        #if DEBUG
        if webView.url?.path == "/" {
            DispatchQueue.main.asyncAfter(deadline:.now()+4) { [weak self] in
                guard let self, self.web.url?.path == "/", !self.signingIn else {return}
                let metrics = """
                (() => [document.querySelectorAll('[data-quiet-add]').length,
                        document.querySelectorAll('[data-quiet-native]').length,
                        document.querySelectorAll('[data-qg-top]').length,
                        document.querySelectorAll('[data-qg-stories]').length,
                        document.querySelectorAll('[data-quiet-dock]').length,
                        document.querySelectorAll('main article').length,
                        ...Array.from(document.querySelectorAll('[data-qg-top]')).map(el=>{
                            const r=(el.querySelector('svg')||el).getBoundingClientRect()
                            return Math.round(r.left+r.width/2)
                        })].join('/'))()
                """
                self.web.evaluateJavaScript(metrics) { result,_ in
                    if let counts=result as? String, counts.range(of:"^[0-9/]{9,30}$",options:.regularExpression) != nil {
                        print("QuietGram layout counts: " + counts)
                    }
                }
            }
        }
        #endif
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { report(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { report(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { refresh() }
    private func report(_ error: Error) {
        pull.endRefreshing()
        let e = error as NSError
        if e.code == NSURLErrorCancelled || (e.domain == "WebKitErrorDomain" && e.code == 102) { return }
        reveal()
        failure = "לא הצלחנו לטעון את אינסטגרם. כדאי לבדוק את החיבור לרשת ולנסות שוב."
    }
}

struct WebSurface: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ view: WKWebView, context: Context) {}
}


private final class DockRelay: NSObject, WKScriptMessageHandlerWithReply {
    weak var owner: Browser?
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let owner, message.frameInfo.isMainFrame, message.webView === owner.web,
              message.frameInfo.securityOrigin.protocol == "https",
              message.frameInfo.securityOrigin.host == owner.web.url?.host,
              let payload = message.body as? [String] else { replyHandler(false,nil); return }
        if payload.count==4,payload.first=="home-action",owner.surface == .home,
           owner.web.url?.path=="/",!owner.signingIn,!owner.viewingReel,owner.dock != nil {
            let account=DockItem.profile.destination(payload[3])?.lastPathComponent
            if payload[1]=="activity" {
                owner.activityInbox=ActivityRoute(path:payload[2],account:account)
            }else if payload[1]=="create" {
                owner.galleryFirst=false;owner.studioOpen=true
            }else{replyHandler(false,nil);return}
            replyHandler(true,nil);return
        }
        if payload==["compose-reel"],owner.surface == .home,!owner.signingIn,!owner.viewingReel {
            owner.web.evaluateJavaScript(DockItem.profile.targetScript){[weak owner] value,_ in
                guard let owner,owner.surface == .home,let targets=value as? [String],let path=targets.first,
                      DockItem.profile.destination(path)?.lastPathComponent.lowercased()==Route.creator else{return}
                owner.composeReel=true
            }
            replyHandler(true,nil);return
        }
        if payload==["settings"],owner.ownProfile,!owner.signingIn,!owner.viewingReel,Route.isCreator(owner.web.url) {
            owner.showSettings=true;replyHandler(true,nil);return
        }
        if payload==["clip-insights"],!owner.signingIn,let ref=ReelRef(url:owner.web.url){
            owner.detail=ref;replyHandler(true,nil);return
        }
        if payload==["profile-views"] {
            guard owner.ownProfile,!owner.signingIn,Route.isCreator(owner.web.url) else{replyHandler("",nil);return}
            Task { @MainActor [weak owner] in
                let views=await ProfileSummary.current()
                guard let owner,owner.ownProfile,Route.isCreator(owner.web.url) else{replyHandler("",nil);return}
                replyHandler(views,nil)
            }
            return
        }
        if payload.count==2,payload[0]=="trial-entry" {
            owner.trialEntry=payload[1]=="shown"
            if !owner.trialEntry {owner.clearPreview()}
            replyHandler(true,nil);return
        }
        if payload.first=="trial-preview" {
            owner.preview(Array(payload.dropFirst()))
            replyHandler(true,nil);return
        }
        if payload == ["new-highlight"],owner.ownProfile,!owner.signingIn,!owner.viewingReel {
            owner.web.evaluateJavaScript(DockItem.profile.targetScript){[weak owner] result,_ in
                guard let owner,owner.ownProfile,let links=result as? [String],let path=links.first,
                      DockItem.profile.destination(path)?.lastPathComponent.lowercased()==Route.creator else{return}
                owner.showHighlight=true
            }
            replyHandler(true,nil);return
        }
        if payload == ["my-trials"] {
            owner.openTrials();replyHandler(true,nil);return
        }
        if payload == ["insights"], !owner.signingIn, !owner.viewingReel, let url=owner.web.url,Route(url) == .page {
            owner.showInsights=true
            replyHandler(true,nil)
            return
        }
        if payload.count == 2, payload[0] == "story-picker", ["prepare","image","media"].contains(payload[1]) {
            owner.armStoryPanel(payload[1])
            replyHandler(true,nil)
            return
        }
        let dock = DockState(payload, url: owner.web.url)
        if owner.dock != dock {
            owner.dock = dock
            #if DEBUG
            if dock != nil {
                print("QuietGram: native controls ready")
                if ProcessInfo.processInfo.arguments.contains("-testMedia") {Task { @MainActor in StoryComposer.checkExport();MediaChecks.checkOnce() }}
            }
            #endif
        }
        if dock != nil {owner.pendingDock = nil;owner.dockReady()}
        replyHandler(dock != nil, nil)
    }
}

final class TabSession: ObservableObject {
    @Published private(set) var active: Browser
    private var retained: [DockItem:Browser] = [:]
    private var accountPath: String?
    private weak var warming:Browser?
    private var searchOrigin:Browser?
    private var navigationGeneration=0
    private var destinations: [DockItem:URL] = [:]
    private var warmedSearch:AccountDirectory?
    func lookupDirectory()->AccountDirectory {
        if let warmedSearch{return warmedSearch}
        let source=AccountDirectory();warmedSearch=source
        return source
    }
    init() {
        active = Browser()
        attach(active)
    }
    private func attach(_ browser: Browser) {
        browser.onLogin = { [weak self, weak browser] in
            guard let self, self.active === browser else { return }
            self.trim()
            self.accountPath = nil
        }
    }
    // Preserve the feed scroll position and active player across tab changes.
    // Only the foreground page receives touches or accessibility focus.
    var mounted:[Browser] {
        // Stable ordering matters when the software keyboard resizes the stack.
        // Keep the previous screen mounted across repeated search/cancel cycles.
        var views=[Browser]()
        for key in [DockItem.home,.profile,.search,.inbox] {
            guard let page=retained[key],!views.contains(where:{$0 === page}) else{continue}
            if page === active || page === searchOrigin || page === warming ||
                (!page.signingIn && page.failure==nil && key.destination(page.web.url?.path ?? "") != nil) {
                views.append(page)
            }
        }
        if let source=searchOrigin,!views.contains(where:{$0 === source}) {views.append(source)}
        if !views.contains(where:{$0 === active}) {views.append(active)}
        return views
    }
    func trim() {
        objectWillChange.send()
        navigationGeneration+=1
        searchOrigin=nil;retained.removeAll();destinations.removeAll();warming=nil;warmedSearch?.web.stopLoading();warmedSearch=nil
    }
    private func openTab(_ key: DockItem, target: URL, dock: DockState) {
        let next = Browser(start: target, secondary: key != .home)
        next.showWhileLoading(dock.selecting(key))
        attach(next)
        retained[key] = next
        display(next)
    }
    // Mount just one profile for both the background scan and a tab tap.
    func profilePage(source:Browser,path:String,refresh:Bool)->Browser? {
        guard active === source || retained[.home] === source,source.surface == .home,
              !source.signingIn, let url=DockItem.profile.destination(path),let dock=source.dock,
              accountPath == nil || accountPath == path else{return nil}
        accountPath=path
        if let saved=retained[.profile],!saved.signingIn,saved.failure==nil,
           saved.web.url?.path==url.path || (saved===warming && saved.web.url==nil) {
            if refresh && saved !== active && !saved.web.isLoading {saved.refresh()}
            return saved
        }
        guard active === source else{return nil}
        let page=Browser(start:url,secondary:true)
        attach(page)
        page.showWhileLoading(dock.selecting(.profile))
        page.web.setAllMediaPlaybackSuspended(true,completionHandler:nil)
        objectWillChange.send()
        warming=page
        retained[.profile]=page
        return page
    }
    private func validReturn(_ page:Browser)->DockItem? {
        let ready = page.dock != nil && page.loading==nil && page.failure==nil &&
            !page.signingIn && !page.viewingReel && page.surface != .search
        guard let tab=SearchExit.destination(url:page.web.url,selected:page.dock?.selected,ready:ready),
              tab != .home || page.surface == .home else{return nil}
        return tab
    }
    func cancelSearch(from source:Browser) {
        guard active === source,source.surface == .search,!source.signingIn else{return}
        navigationGeneration+=1
        let prior=searchOrigin
        searchOrigin=nil
        if let prior,prior !== source,validReturn(prior) != nil {
            display(prior)
        } else {
            returnHome()
        }
    }
    func returnHome() {
        if let home=retained[.home],home !== active,validReturn(home) == .home {
            display(home)
        } else if active.surface == .search || active.keepsSearch {
            // Never navigate the masked Explore document in place. Its empty
            // web surface would replace the native search before Home is ready.
            let page=Browser(start:Route.home)
            if let bar=active.dock ?? active.pendingDock {page.showWhileLoading(bar.selecting(.home))}
            attach(page)
            retained[.home]=page
            display(page)
        } else {active.load(Route.home)}
    }
    private func display(_ next: Browser) {
        guard next !== active else { return }
        navigationGeneration+=1
        if next.surface == .search && active.surface != .search {
            searchOrigin=validReturn(active) != nil ? active:nil
        } else if next.surface != .search {searchOrigin=nil}
        active.web.endEditing(true)
        active.web.setAllMediaPlaybackSuspended(true, completionHandler:nil)
        if warming===next {warming=nil}
        active = next
        next.web.setAllMediaPlaybackSuspended(false, completionHandler:nil)
    }
    func select(_ key: DockItem) {
        let from = active
        if let pending=from.pendingDock, from.dock == nil {
            guard key != pending.selected else { return }
            if let saved=retained[key], saved !== from, saved.dock?.selected == key, !saved.signingIn {
                display(saved)
            } else if let target = destinations[key] {
                openTab(key,target:target,dock:pending)
            } else if key == .home { returnHome() }
            return
        }
        guard let dock = from.dock, dock.items.contains(key), !from.signingIn, !from.viewingReel else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        if key == .search {
            let source=lookupDirectory()
            if source.web.url==nil && !source.web.isLoading {source.reload()}
        }
        if (key == .home && from.surface == .home) || (key == .search && from.surface == .search) {
            from.reselect.send(key)
            return
        }
        if key == .search && from.keepsSearch,
           let previous=from.web.backForwardList.backList.last(where:{PersonalSurface($0.url) == .search}) {
            from.web.go(to:previous)
            return
        }
        navigationGeneration+=1
        let request=navigationGeneration
        let script = key.targetScript
        from.web.evaluateJavaScript(script) { [weak self, weak from] value, _ in
            guard let self, let from, self.navigationGeneration==request,self.active === from, from.dock == dock, !from.signingIn, !from.viewingReel else { return }
            let links = value as? [String] ?? []
            guard key != .new, links.count == 5, let target = key.destination(links[0]),
                  DockItem.profile.destination(links[1]) != nil else {
                from.tap(key)
                return
            }
            if self.accountPath != links[1] {
                self.trim()
                self.accountPath = links[1]
            }
            for (item, path) in zip([DockItem.profile,.home,.inbox,.search], links.dropFirst()) {
                self.destinations[item] = item.destination(path)
            }
            self.retained = self.retained.filter { $0.value !== from }
            if let current = dock.selected, current.destination(from.web.url?.path ?? "") != nil {
                self.retained[current] = from
                if current == key { from.tap(key); return }
            }
            if let cached = self.retained[key],cached !== from,!cached.signingIn,cached.failure==nil,
               (cached.dock?.selected == key || cached.pendingDock?.selected == key || cached === self.warming),
               (cached.web.url?.path == target.path || (cached === self.warming && cached.web.url==nil)) {
                if cached.dock==nil {cached.showWhileLoading(dock.selecting(key))}
                #if DEBUG
                print("QuietGram reused tab",key.rawValue)
                #endif
                self.display(cached)
            } else {
                self.openTab(key,target:target,dock:dock)
            }
        }
    }
}

struct TouchStyle:ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var compact=false
    func makeBody(configuration:Configuration)->some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.64:1)
            .scaleEffect(!reduce && configuration.isPressed ? (compact ? 0.93:0.985):1)
            .animation(reduce ? nil:.easeOut(duration:configuration.isPressed ? 0.07:0.16),value:configuration.isPressed)
    }
}
private struct DockButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduce ? 0.91 : 1)
            .opacity(configuration.isPressed ? 0.63 : 1)
            .animation(reduce ? nil : .spring(response:0.22,dampingFraction:0.72),value:configuration.isPressed)
    }
}

private struct TabMark: Shape {
    let item: DockItem
    func path(in rect: CGRect) -> Path {
        var p=Path()
        switch item {
        case .home:
            p.move(to:.init(x:2.1,y:10.3))
            p.addLine(to:.init(x:10.9,y:2.7))
            p.addQuadCurve(to:.init(x:13.1,y:2.7),control:.init(x:12,y:1.7))
            p.addLine(to:.init(x:21.9,y:10.3))
            p.addLine(to:.init(x:21.9,y:20.6))
            p.addQuadCurve(to:.init(x:20.5,y:22),control:.init(x:21.9,y:22))
            p.addLine(to:.init(x:15.2,y:22))
            p.addLine(to:.init(x:15.2,y:16.8))
            p.addCurve(to:.init(x:8.8,y:16.8),control1:.init(x:15.2,y:12.5),control2:.init(x:8.8,y:12.5))
            p.addLine(to:.init(x:8.8,y:22))
            p.addLine(to:.init(x:3.5,y:22))
            p.addQuadCurve(to:.init(x:2.1,y:20.6),control:.init(x:2.1,y:22))
            p.closeSubpath()
        case .inbox:
            p.move(to:.init(x:3.4,y:3.1))
            p.addLine(to:.init(x:20.7,y:3.1))
            p.addQuadCurve(to:.init(x:22,y:5.4),control:.init(x:23.3,y:3.1))
            p.addLine(to:.init(x:13.5,y:20.8))
            p.addQuadCurve(to:.init(x:10.7,y:20.5),control:.init(x:11.8,y:23.4))
            p.addLine(to:.init(x:8.4,y:13.1))
            p.addLine(to:.init(x:2,y:5.5))
            p.addQuadCurve(to:.init(x:3.4,y:3.1),control:.init(x:0.1,y:3.1))
            p.closeSubpath()
            p.move(to:.init(x:8.4,y:13.1));p.addLine(to:.init(x:16.1,y:7.4))
        case .search:
            p.addEllipse(in:.init(x:2.2,y:2.2,width:16.4,height:16.4))
            p.move(to:.init(x:16.4,y:16.4));p.addLine(to:.init(x:22,y:22))
        case .new:
            p.move(to:.init(x:12,y:2));p.addLine(to:.init(x:12,y:22))
            p.move(to:.init(x:2,y:12));p.addLine(to:.init(x:22,y:12))
        case .profile: break
        }
        return p.applying(.init(scaleX:rect.width/24,y:rect.height/24))
    }
}

struct DockGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @ViewBuilder func body(content: Content) -> some View {
        if solid {
            content.background(Color(uiColor:.systemBackground),in:Capsule())
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content.background(.regularMaterial,in:Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(0.09),lineWidth:0.6))
                .shadow(color:.black.opacity(0.11),radius:10,y:3)
        }
    }
}

private struct TabArtwork: View {
    let item: DockItem
    let selected: Bool
    @ViewBuilder var body: some View {
        if item == .profile {
            Image(systemName:selected ? "person.crop.circle.fill":"person.crop.circle")
                .font(.system(size:22,weight:.medium)).frame(width:24,height:24)
        } else {
            ZStack {
                let mark = TabMark(item:item)
                if selected && item == .home { mark.fill(.primary) }
                mark.stroke(style:StrokeStyle(lineWidth:selected ? 2.65:2.0,lineCap:.round,lineJoin:.round))
            }.frame(width:24,height:24)
        }
    }
}

private struct NativeDock: View {
    let compact: Bool
    let width: CGFloat
    private var targetHeight: CGFloat { compact ? 44 : 50 }
    let dock: DockState
    let select: (DockItem) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Namespace private var motion
    var body: some View {
        HStack(spacing: 0) {
            ForEach(dock.items.filter{$0 != .new}) { item in
                let selected = dock.selected == item
                Button { select(item) } label: {
                    ZStack {
                        if selected {
                            Capsule().fill(Color.primary.opacity(0.08)).padding(.horizontal,-5)
                                .matchedGeometryEffect(id:"current",in:motion)
                        }
                        Group {
                            if item == .profile,let data=dock.thumbnail,let portrait=CoverPool.image(data){
                                Image(uiImage:portrait).resizable().scaledToFill().frame(width:22,height:22)
                                    .clipShape(Circle()).padding(2).overlay(Circle().strokeBorder(.primary,lineWidth:selected ? 1.8:0))
                            }else{TabArtwork(item:item, selected:selected)}
                        }
                            .scaleEffect(compact ? 0.84:1)
                            .environment(\.layoutDirection,.leftToRight)
                            .overlay(alignment:.topTrailing) {
                                if item == .inbox && dock.unread {
                                    Circle().fill(Color.red).frame(width:8,height:8).offset(x:4,y:-2)
                                }
                            }
                    }.frame(maxWidth:.infinity,minHeight:targetHeight,maxHeight:targetHeight).contentShape(Rectangle())
                }
                .accessibilityLabel(item.label + (item == .inbox && dock.unread ? ", הודעות חדשות" : ""))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .buttonStyle(DockButtonStyle())
            }
        }
        .environment(\.layoutDirection,.leftToRight)
        .foregroundStyle(.primary).padding(.vertical,compact ? 3:5).padding(.horizontal,compact ? 8:10)
        .frame(maxWidth:460)
        .modifier(DockGlass())
        .padding(.horizontal,FeedChrome.sideInset(width:width,compact:compact))
        .padding(.bottom,compact ? -8:-11)
        .animation(reduce ? nil : .spring(response:0.30,dampingFraction:0.88),value:compact)
        .animation(reduce ? nil : .spring(response:0.27,dampingFraction:0.86),value:dock.selected)
    }
}

// Placeholder geometry mirrors the final content, with a single subtle pulse.
struct LoadingLayout:View {
    let kind:LoadLayout
    var preview:UIImage?=nil
    var count=5
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var dim=false
    private var tint:Color {Color(uiColor:.tertiarySystemFill)}
    private func line(_ width:CGFloat?=nil,_ height:CGFloat=12)->some View {
        RoundedRectangle(cornerRadius:min(7,height/2)).fill(tint).frame(width:width,height:height)
    }
    private func portrait(_ size:CGFloat)->some View {
        Circle().fill(tint).frame(width:size,height:size)
    }
    private func heading(_ size:CGFloat)->some View {
        HStack(spacing:11){
            portrait(size)
            VStack(alignment:.leading,spacing:7){
                line(104,12)
                if size>40 {line(146,10)}
            }
            Spacer()
            line(23,5)
        }.padding(.horizontal,14)
    }
    private var post:some View {
        VStack(alignment:.leading,spacing:0){
            Rectangle().fill(tint).aspectRatio(0.633,contentMode:.fit)
                .overlay(alignment:.top){heading(34).frame(height:54)}
            HStack(spacing:16){portrait(21);portrait(21);portrait(21);Spacer();line(51,10)}
                .padding(.horizontal,14).frame(height:48)
            line(230).padding(.leading,14)
        }
    }
    private var profile:some View {
        VStack(alignment:.leading,spacing:16){
            HStack{line(23,18);Spacer();line(140,17);Spacer();line(23,16)}.frame(height:43)
            HStack(spacing:22){
                portrait(82)
                VStack(alignment:.leading,spacing:13){
                    line(112)
                    HStack{ForEach(0..<3,id:\.self){_ in
                        VStack(alignment:.leading,spacing:6){line(36,14);line(nil,10)}
                    }}
                }
            }
            VStack(alignment:.leading,spacing:8){line(175);line(232);line(128)}
            HStack{line(nil,34);line(nil,34)}
            HStack(spacing:16){ForEach(0..<4,id:\.self){_ in portrait(60)}}
            HStack{ForEach(0..<3,id:\.self){_ in Spacer();line(23,22);Spacer()}}.padding(.top,10)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:2),count:3),spacing:2){
                ForEach(0..<9,id:\.self){_ in Rectangle().fill(tint).aspectRatio(0.75,contentMode:.fit)}
            }.padding(.horizontal,-16)
        }.padding(.horizontal,16)
    }
    @ViewBuilder private var content:some View {
        switch kind {
        case .home:
            HStack{line(23,22);Spacer();line(115,24);Spacer();line(23,22)}.padding(.horizontal,22).frame(height:48)
            VStack(spacing:7){portrait(74);line(60,9)}.padding(.leading,15).frame(height:112)
            if let preview {
                Rectangle().fill(Color.black).aspectRatio(0.633,contentMode:.fit)
                    .overlay{Image(uiImage:preview).resizable().scaledToFill()}.clipped()
            } else {post}
        case .feedRow,.post:post
        case .profile:profile
        case .inbox,.accounts:
            if kind == .inbox {
                HStack{line(154,20);Spacer();line(24,22)}.padding(.horizontal,16).frame(height:52)
                line(nil,38).padding(.horizontal,16).padding(.bottom,15)
            }
            ForEach(0..<(kind == .inbox ? 9:count),id:\.self){_ in
                heading(kind == .inbox ? 56:44).frame(height:kind == .inbox ? 74:58)
            }
        case .chat:
            heading(36).frame(height:56)
            ForEach(0..<6,id:\.self){i in
                HStack{
                    if i%3==0 {Spacer()}
                    line(i%2==0 ? 155:210,37)
                    if i%3 != 0 {Spacer()}
                }.padding(.horizontal,15).padding(.top,11)
            }
        case .insights:
            HStack(spacing:12){
                RoundedRectangle(cornerRadius:12).fill(tint)
                VStack(spacing:12){RoundedRectangle(cornerRadius:12).fill(tint);RoundedRectangle(cornerRadius:12).fill(tint)}
            }.frame(height:207)
        case .reel:
            Spacer()
            VStack(alignment:.leading,spacing:12){
                HStack{portrait(36);line(114)}
                line(211);line(137)
            }.padding(20).padding(.bottom,35).colorScheme(.dark)
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:0){content}
            .frame(maxWidth:.infinity,alignment:.topLeading)
            .opacity(reduce || preview != nil ? 1:(dim ? 0.57:1))
            .onAppear{if !reduce {withAnimation(.easeInOut(duration:0.88).repeatForever(autoreverses:true)){dim=true}}}
            .accessibilityElement(children:.ignore).accessibilityLabel("טוען תוכן")
            .allowsHitTesting(false)
    }
}

struct RootView: View {
    @StateObject private var session = TabSession()
    var body: some View {
        ZStack {
            ForEach(session.mounted,id:\.self){page in
                let visible=page === session.active
                PageView(browser:page,session:session,visible:visible)
                    .opacity(visible ? 1:0).allowsHitTesting(visible).accessibilityHidden(!visible)
                    .zIndex(visible ? 1:0)
            }
        }
            .task{
                // WebKit startup, owner verification and local decoding are independent.
                async let restored=MovieLinks.restore()
                _ = await CreatorCache.read()
                _ = await restored
            }
            .onReceive(MovieLinks.updated){_ in
                let home=session.active
                Task { @MainActor in await home.prepareFirstFrame() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                session.trim()
                CreatorCache.reset(); CoverPool.shared.removeAllObjects();MovieLinks.discardPrepared()
            }
    }
}

// Keep the signed-in page for the logo, create and activity buttons.
// The story below it belongs to the native feed.
// The full viewport keeps Instagram's responsive layout and hit targets intact.
private struct PageViewport:UIViewRepresentable {
    let web:WKWebView
    var headerViewport:CGFloat?=nil
    var scrollEnabled=true
    final class Host:UIView {
        weak var page:WKWebView?
        var viewport:CGFloat?
        override func layoutSubviews(){
            super.layoutSubviews()
            guard let page,page.superview===self else{return}
            page.frame=CGRect(origin:.zero,size:CGSize(width:bounds.width,height:viewport ?? bounds.height))
        }
    }
    func makeUIView(context:Context)->Host {
        let host=Host()
        host.clipsToBounds=true
        return host
    }
    func updateUIView(_ host:Host,context:Context){
        if web.superview !== host {
            host.addSubview(web)
            host.page=web
        }
        if web.scrollView.isScrollEnabled != scrollEnabled {web.scrollView.isScrollEnabled=scrollEnabled}
        host.viewport=headerViewport
        host.setNeedsLayout()
    }
}

private struct FeedOffset:PreferenceKey {
    static let defaultValue:CGFloat=0
    static func reduce(value:inout CGFloat,nextValue:()->CGFloat){value=max(value,nextValue())}
}

private struct PageView: View {
    @Environment(\.scenePhase) private var profilePhase
    @ObservedObject var browser: Browser
    let session: TabSession
    let visible:Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.layoutDirection) var direction
    @State private var keyboard = false
    @State private var showHelp = false
    @State private var compactFeed=false
    @State private var needsHomeRetry=false
    private var missingHome:Bool {
        visible && browser.surface == .home && browser.dock == nil && browser.loading == nil &&
        !browser.signingIn && !browser.viewingReel && browser.failure==nil
    }
    private var personal:Bool {
        browser.surface == .home && browser.dock != nil && !browser.signingIn && !browser.viewingReel && browser.failure == nil
    }
    @Environment(\.openURL) var openURL
    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            if browser.viewingReel { Color.black.ignoresSafeArea() }
            if personal {
                PersonalHome(browser:browser,visible:visible,profile:{session.select(.profile)}) { path,refresh in
                    session.profilePage(source:browser,path:path,refresh:refresh)
                }
                .onPreferenceChange(FeedOffset.self){offset in
                    let next=FeedChrome.compact(offset:offset,wasCompact:compactFeed)
                    if next != compactFeed {compactFeed=next}
                }
            } else {
                PageViewport(web:browser.web,scrollEnabled:!browser.viewingReel)
                    .safeAreaInset(edge:.bottom,spacing:0) {
                        if browser.signingIn && browser.failure==nil {
                            Button("נתקעת בכניסה?") { showHelp = true }
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth:.infinity,minHeight:44)
                                .background(Color(uiColor:.systemBackground))
                        }
                    }
            }
            if browser.keepsSearch && !browser.signingIn {
                let showing=browser.surface == .search && browser.failure == nil && !browser.viewingReel
                AccountSearch(browser:browser,visible:visible && showing,cancel:{session.cancelSearch(from:browser)},directory:session.lookupDirectory())
                    .opacity(showing ? 1:0).allowsHitTesting(showing && visible)
                    .accessibilityHidden(!showing || !visible)
            }
            ZStack {
                if let kind=browser.loading,!browser.signingIn,browser.failure==nil {
                    GeometryReader{geo in
                        LoadingLayout(kind:kind,preview:browser.firstCover)
                            .frame(width:geo.size.width,height:geo.size.height,alignment:.topLeading).clipped()
                            .background(kind == .reel ? Color.black:Color(uiColor:.systemBackground))
                            .contentShape(Rectangle())
                    }.transition(.asymmetric(insertion:.identity,removal:.opacity))
                }
            }.animation(reduce ? nil:.easeOut(duration:0.16),value:browser.loading)
            if browser.secondary && !(browser.surface == .search && browser.fullSearch) && !keyboard && !browser.signingIn && !browser.viewingReel && browser.failure == nil && browser.dock != nil {
                HStack(spacing:0) {
                    Color.clear.frame(width:15).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance:18).onEnded { drag in
                            let travel = drag.translation.width * (direction == .rightToLeft ? -1 : 1)
                            if travel > 55 && travel > abs(drag.translation.height)*1.5 {
                                if browser.web.canGoBack { browser.back() } else { session.returnHome() }
                            }
                        })
                    Spacer()
                }.accessibilityHidden(true)
            }
            if let dock = browser.dock ?? browser.pendingDock, !(browser.surface == .search && browser.fullSearch), !keyboard, !browser.viewingReel, !browser.signingIn, browser.failure == nil {
                GeometryReader { dockArea in
                  VStack(spacing:0) {
                    Spacer()
                    if browser.ownReels && !browser.trialEntry {
                        Button{browser.openTrials()} label:{Label("Trial reels",systemImage:"play.rectangle.on.rectangle")}
                            .font(.footnote.bold()).padding(.horizontal,16).frame(height:40)
                            .background(.regularMaterial,in:Capsule()).padding(.bottom,5)
                    }
                    NativeDock(compact:personal && compactFeed,width:dockArea.size.width,
                               dock:dock,select:session.select)
                  }.frame(maxWidth:.infinity)
                }
            }
            if let ref=browser.ownClip,browser.failure==nil,!browser.signingIn {
                VStack{Spacer();HStack{
                    Spacer()
                    Button{browser.detail=ref}label:{
                        Label("View insights",systemImage:"chart.bar").font(.system(size:14,weight:.semibold))
                            .padding(.horizontal,15).frame(height:44).background(.ultraThinMaterial,in:Capsule())
                    }.buttonStyle(.plain)
                    Spacer()
                }.padding(.bottom,browser.dock==nil ? 6:78)}
            }
            if browser.viewingReel && browser.failure == nil {
                VStack {
                    HStack {
                        Button(action: browser.back) {
                            Image(systemName: "xmark").font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white).frame(width: 34, height: 34)
                                .background(.black.opacity(0.48), in: Circle())
                                .frame(width: 46, height: 46).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("סגירת הריל וחזרה")
                        Spacer()
                    }
                    Spacer()
                }.padding(.leading, 7).padding(.top, 3).environment(\.layoutDirection, .leftToRight)
            }
            if missingHome && needsHomeRetry {
                VStack(spacing:12){
                    Text("Home couldn’t load").font(.headline)
                    Button("Reload Home"){needsHomeRetry=false;browser.load(Route.home)}
                        .buttonStyle(.borderedProminent)
                }.padding(22).background(.regularMaterial,in:RoundedRectangle(cornerRadius:18))
            }
            if let error = browser.failure {
                VStack(spacing: 18) {
                    Image(systemName: "wifi.exclamationmark").font(.system(size: 34)).foregroundStyle(.secondary)
                    Text(error).font(.body).multilineTextAlignment(.center)
                    Button("ניסיון נוסף", action: browser.refresh).buttonStyle(.borderedProminent)
                    Button("חזרה לדף הבית") { session.returnHome() }
                }.padding(32).frame(maxWidth:.infinity,maxHeight:.infinity)
                .background(Color(uiColor:.systemBackground))
            }
        }
        .modifier(ForegroundRefresh(interval:180,enabled:visible && !keyboard && !browser.signingIn && browser.dock?.selected == .inbox){
            let web=browser.web
            guard let path=web.url?.path,DockItem.inbox.destination(path) != nil,!web.isLoading,
                  web.scrollView.contentOffset.y<5,!web.scrollView.isDragging,!web.scrollView.isDecelerating else{return}
            web.evaluateJavaScript("!document.querySelector('input:focus,textarea:focus,[contenteditable=true]:focus,[role=dialog],input[type=search]:not(:placeholder-shown)') && !Array.from(document.querySelectorAll('main *')).some(n=>n.scrollTop>8)"){value,_ in
                if value as? Bool==true,visible,browser.web.url?.path==path,!keyboard,!web.isLoading {web.reload()}
            }
        })
        .task(id:missingHome) {
            needsHomeRetry=false
            guard missingHome else{return}
            try? await Task.sleep(nanoseconds:320_000_000)
            guard !Task.isCancelled,missingHome else{return}
            // A background page may have lost the native dock handshake.
            // Leave login, consent and Instagram dialogs untouched.
            let masked=try? await browser.web.evaluateJavaScript("window.quietRestoreHome?.()") as? Bool
            guard !Task.isCancelled,masked != false else{return}
            try? await Task.sleep(nanoseconds:1_200_000_000)
            guard !Task.isCancelled,missingHome else{return}
            needsHomeRetry=true
        }
        .onReceive(NotificationCenter.default.publisher(for:ProfileSummary.changed).merge(with:NotificationCenter.default.publisher(for:UIApplication.didBecomeActiveNotification))){ _ in
            if browser.ownProfile {browser.web.evaluateJavaScript("window.quietUpdateViews?.();void 0")}
        }
        .sheet(isPresented:$browser.metaSetup){ReelConnection(initial:true).presentationDetents([.large])}
        .fullScreenCover(item:$browser.activityInbox){route in ActivityInbox(route:route)}
        .fullScreenCover(isPresented:$browser.studioOpen){
            StoryComposer(request:StoryRequest(allowMovies:false,studio:true){_ in},galleryFirst:browser.galleryFirst,portrait:browser.dock?.thumbnail){_ in browser.studioOpen=false}
                .interactiveDismissDisabled()
        }
        .fullScreenCover(isPresented:$browser.composeReel){ReelStudio(trial:false)}
        .fullScreenCover(isPresented:$browser.showTrials){CreatorShelf()}
        .fullScreenCover(isPresented:$browser.showHighlight){
            HighlightEditor{if browser.ownProfile {browser.refresh()}}
        }
        .fullScreenCover(item:$browser.detail){item in ReelInsights(ref:item)}
        .fullScreenCover(isPresented:$browser.showSettings){SettingsHub(browser:browser)}
        .task(id:visible && browser.ownProfile && !browser.showInsights && !browser.showSettings && profilePhase == .active){
            guard profilePhase == .active else{return}
            guard visible,browser.ownProfile,!browser.showInsights,!browser.showSettings,!browser.signingIn,
                  let path=try? await browser.web.evaluateJavaScript("window.quietTarget?.('profile')?.[1]") as? String,
                  DockItem.profile.destination(path)?.lastPathComponent.lowercased()==Route.creator else{return}
            while !Task.isCancelled {
                await ProfileSummary.synchronize()
                guard !Task.isCancelled else{return}
                _ = try? await browser.web.evaluateJavaScript("window.quietUpdateViews?.();void 0")
                let next=DailyReport.pacific.date(byAdding:.day,value:1,to:DailyReport.pacific.startOfDay(for:Date()))!
                let delay=max(1,min(300,next.timeIntervalSinceNow+1))
                do{try await Task.sleep(nanoseconds:UInt64(delay*1e9))}catch{return}
            }
        }
        .fullScreenCover(isPresented:$browser.showInsights){QuietInsightsView(source:browser.web)}
        .fullScreenCover(item:$browser.storyRequest) { request in
            StoryComposer(request:request) { url in
                browser.storyRequest=nil
                request.finish(url)
            }
            .interactiveDismissDisabled()

        }
        .onChange(of:visible){_ in keyboard=false}
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboard = visible }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboard = false }
        .alert("עזרה בכניסה", isPresented: Binding(
            get: { showHelp || browser.blockedSignIn },
            set: { if !$0 { showHelp = false; browser.blockedSignIn = false } }
        )) {
            Button("פתיחת מסך הכניסה מחדש") { browser.load(Route.login) }
            Button("מעבר לדף הבית") { browser.load(Route.home) }
            Button("חזרה לאימות", role: .cancel) {}
        } message: {
            if browser.blockedSignIn {
                Text("הקישור יוצא מאתר אינסטגרם ולכן לא נפתח. חזור לאימות ובחר דרך אחרת אם היא זמינה.")
            } else {
                Text("אם מופיעה בקשה לזיהוי פנים, בחר ״לנסות בדרך אחרת״. במסך הכניסה השתמש בשם משתמש ובסיסמה או בקוד אם אינסטגרם מציעה זאת. אם כבר סיימת את האימות, נסה לעבור לדף הבית.")
            }
        }
        .preferredColorScheme(browser.viewingReel ? .dark : nil)
        .alert("לפתוח קישור מחוץ לאפליקציה?", isPresented: Binding(get:{browser.external != nil},set:{if !$0 {browser.external = nil}}), presenting: browser.external) { url in
            Button("פתיחה") { openURL(url) }
            Button("ביטול",role:.cancel) {}
        } message: { url in Text(url.host ?? "") }
    }
}

// Keeping the actual search page separate lets it receive DOM focus without
// displaying the Explore grid or moving the keyboard out of the native field.
// Use the signed-in account's own editor. Only the initial New control is activated.
private final class HighlightPage:NSObject,ObservableObject,WKNavigationDelegate {
    let web:WKWebView
    override init(){
        let c=WKWebViewConfiguration()
        c.websiteDataStore = .default()
        c.defaultWebpagePreferences.preferredContentMode = .desktop
        c.mediaTypesRequiringUserActionForPlayback = .all
        web=WKWebView(frame:CGRect(x:0,y:0,width:1120,height:880),configuration:c)
        super.init()
        web.navigationDelegate=self
        web.allowsLinkPreview=false
        web.scrollView.contentInsetAdjustmentBehavior = .never
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
        guard action.targetFrame?.isMainFrame==true,let url=action.request.url,Route(url) == .page,
              url.host=="www.instagram.com",Route.isCreator(url) || url.path=="/archive/stories" || url.path.hasPrefix("/stories/highlights/") else{
            decisionHandler(.cancel);return
        }
        decisionHandler(.allow)
    }
    static let locate = #"""
    if(location.origin!=='https://www.instagram.com'||location.pathname.replace(/\/+$/,'').toLowerCase()!=='/'+owner)return 'wait';
    const live=n=>n.getBoundingClientRect().width>0 && n.getBoundingClientRect().height>0;
    const dialog=[...document.querySelectorAll('[role="dialog"],dialog[open]')].find(live);
    if(dialog){
      if(!window.qgStartedHighlight && !/new highlight|highlight name|נבחר חדש|שם הנבחר/i.test(dialog.innerText))return 'wait';
      window.qgStartedHighlight=true;
      if(!document.getElementById('qg-highlight-size')){
        const style=document.createElement('style');style.id='qg-highlight-size';
        style.textContent='body *:not(:has([role=dialog],dialog[open])):not([role=dialog],dialog[open],[role=dialog] *,dialog[open] *){visibility:hidden!important;pointer-events:none!important} [role=dialog]{max-width:96vw!important;max-height:95vh!important} [role=dialog] input{font-size:16px!important} [role=dialog] > div{max-width:96vw!important}';
        document.head.appendChild(style);
        const v=document.querySelector('meta[name=viewport]')||document.createElement('meta');
        v.name='viewport';v.content='width=device-width, initial-scale=1.0';if(!v.isConnected)document.head.appendChild(v);
      }
      return 'open';
    }
    if(window.qgStartedHighlight)return 'closed';
    if(window.qgRequestedHighlight)return 'pending';
    if(!document.querySelector('a[href*="/accounts/edit"],a[href*="/archive/stories"]'))return 'wait';
    const add=[...document.querySelectorAll('main button,main [role="button"],[role="main"] [role="button"]')].find(n=>{
      if(!live(n)||n.closest('article,nav,aside'))return false;
      const label=(n.innerText||'').replace(/[\u200e\u200f]/g,'').trim();
      const desc=[n.getAttribute('aria-label'),n.querySelector('svg')?.getAttribute('aria-label')].join(' ');
      return /^(new highlight|נבחר חדש)$/i.test(label) || (/^(new|חדש)$/i.test(label)&&
        (/plus|חיבור|חדש|new/i.test(desc)||n.parentElement?.parentElement?.querySelector('a[href*="/stories/highlights/"]')));
    });
    if(!add)return 'wait';
    window.qgRequestedHighlight=true;
    add.click();
    return 'pending';
    """#
}
struct HighlightEditor:View {
    let finished:()->Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var page=HighlightPage()
    @State private var visible=false
    @State private var failed=false
    @State private var attempt=0
    @MainActor private func begin() async {
        visible=false;failed=false
        guard let url=PersonalSurface.account(Route.creator) else{return}
        page.web.load(URLRequest(url:url.appending(queryItems:[URLQueryItem(name:"hl",value:"en")])))
        var waits=0,missing=0
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds:visible ? 550_000_000:220_000_000)
            guard !Task.isCancelled else{return}
            let result=try? await page.web.callAsyncJavaScript(HighlightPage.locate,arguments:["owner":Route.creator],in:nil,contentWorld:.defaultClient) as? String
            guard !Task.isCancelled else{return}
            if result=="open"{
                if !visible {
                    #if DEBUG
                    print("QuietGram highlight editor ready")
                    #endif
                    visible=true
                }
                missing=0
            } else if visible && result=="closed" {
                missing+=1
                if missing>=3 {dismiss();finished();return}
            } else if !visible {
                waits+=1
                if waits>=65 {failed=true;return}
            }
        }
    }
    var body:some View {
        VStack(spacing:0){
            HStack{
                Button{dismiss()} label:{Image(systemName:"xmark").frame(width:44,height:44).modifier(DockGlass())}
                Spacer();Text("New highlight").font(.headline);Spacer();Color.clear.frame(width:44,height:44)
            }.padding(.horizontal,16).frame(height:56)
            GeometryReader { geo in
                ZStack {
                    WebSurface(web:page.web).frame(width:visible ? geo.size.width:1120,height:visible ? geo.size.height:880)
                        .opacity(visible ? 1:0.001).allowsHitTesting(visible).accessibilityHidden(!visible)
                    if !visible {
                        if failed {
                            VStack(spacing:16){
                                Text("Instagram couldn’t open the highlight editor.").multilineTextAlignment(.center)
                                Button("Try again"){attempt+=1}.buttonStyle(.borderedProminent)
                            }.padding(24)
                        } else {ProgressView().controlSize(.large)}
                    }
                }.frame(width:geo.size.width,height:geo.size.height).clipped()
            }
        }.environment(\.layoutDirection,.leftToRight)
            .task(id:attempt){await begin()}.onDisappear{page.web.stopLoading()}
    }
}

private final class SearchWebView:WKWebView {
    override var canBecomeFirstResponder:Bool {false}
}
final class AccountDirectory:NSObject,ObservableObject,WKNavigationDelegate {
    let web:WKWebView
    private static let start=URL(string:"https://www.instagram.com/explore/?hl=en")!
    override init(){
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.allowsInlineMediaPlayback=true
        web=SearchWebView(frame:CGRect(x:0,y:0,width:1180,height:920),configuration:config)
        super.init()
        web.navigationDelegate=self
        web.isUserInteractionEnabled=false
        web.allowsLinkPreview=false
        web.scrollView.contentInsetAdjustmentBehavior = .never
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
        guard let url=action.request.url,action.targetFrame?.isMainFrame==true,
              url.host=="www.instagram.com",PersonalSurface(url) == .search else {decisionHandler(.cancel);return}
        decisionHandler(.allow)
    }
    var results=SearchMemo()
    @MainActor func more(_ term:String,existing:[AccountHit])async->[AccountHit]{
        guard !term.isEmpty,existing.count<AccountLookup.profileLimit else{return existing}
        // A cache hit can belong to another visible query. Restore the actual field first.
        if let visible=await search(term,limit:1),!Task.isCancelled{
            let merged=AccountLookup.profiles(existing+visible,[],term:term)
            if merged.count>existing.count{results.insert(merged,for:term);return merged}
        }
        for i in 0..<9{
            guard !Task.isCancelled else{return existing}
            if i==0 || i==4{
                _=try? await web.callAsyncJavaScript(AccountLookup.nextPage,arguments:["term":term,"known":existing.map(\.id)],in:nil,contentWorld:.page)
            }
            do{try await Task.sleep(nanoseconds:200_000_000)}catch{return existing}
            guard !Task.isCancelled,let chunk=await search(term,limit:1),!Task.isCancelled else{continue}
            let joined=AccountLookup.profiles(existing+chunk,[],term:term)
            if joined.count>existing.count{results.insert(joined,for:term);return joined}
        }
        return existing
    }
    func reload(){results=SearchMemo();web.load(URLRequest(url:Self.start))}
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView){reload()}
    @MainActor func search(_ term:String,limit:Int=39) async -> [AccountHit]? {
        guard !term.isEmpty else{return []}
        if web.url==nil && !web.isLoading {reload()}
        var last="loading"
        for attempt in 0..<limit {
            guard !Task.isCancelled else{return nil}
            if let reply=try? await web.callAsyncJavaScript(AccountLookup.script,arguments:["term":term],in:nil,contentWorld:.page) as? [String:Any],
               let state=reply["state"] as? String {
                guard !Task.isCancelled else{return nil}
                last=state
                if let rows=reply["rows"] as? [[String]] {
                    let results=rows.compactMap { row -> AccountHit? in
                        guard row.count==4,PersonalSurface.account(row[0]) != nil else{return nil}
                        return AccountHit(id:row[0],name:row[1],picture:PersonalSurface.media(row[2]),verified:row[3]=="1" ? true:nil)
                    }
                    let valid=AccountLookup.combined(results,[],term:term)
                    if !valid.isEmpty {
                        #if DEBUG
                        print("QuietGram search results",valid.count)
                        #endif
                        if limit>1{self.results.insert(valid,for:term)}
                        return valid
                    }
                }
            }
            let delay:UInt64 = last=="opening" && attempt<8 ? 16 : (attempt<8 ? 68:275)
            try? await Task.sleep(nanoseconds:delay*1_000_000)
        }
        #if DEBUG
        print("QuietGram search ended",last)
        #endif
        return last=="results" ? []:nil
    }
}

// One web view per search screen, reused sequentially for visible accounts.
// Restrict top-level requests to the exact profile. Never preload a story.
private final class StoryIndicators:NSObject,ObservableObject,WKNavigationDelegate {
    private struct Check {
        let available:Bool
        let seen:Bool
        let followers:String
        let date:Date
    }
    @Published private var cache:[String:Check]=[:]
    @Published private(set) var web:WKWebView?
    private var target:ProfileStory?
    private func cached(_ id:String)->Check? {
        guard let item=cache[id], Date().timeIntervalSince(item.date)<120 else{return nil}
        return item
    }
    func available(_ id:String)->Bool {cached(id)?.available==true}
    func watched(_ id:String)->Bool{cached(id)?.seen==true}
    func subtitle(_ hit:AccountHit)->String {
        let count=cached(hit.id)?.followers ?? ""
        return AccountLookup.subtitle(hit.name,followers:count)
    }
    func reviewed(_ id:String,finished:Bool) {
        if finished{cache[id]=Check(available:true,seen:true,followers:cache[id]?.followers ?? "",date:Date())}
        else{cache[id]=nil}
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void) {
        guard let target,let url=action.request.url,action.targetFrame?.isMainFrame==true,
              Route(url) == .page,url.host==target.profile.host,url.path.lowercased()==target.profile.path.lowercased()
        else{decisionHandler(.cancel);return}
        decisionHandler(.allow)
    }
    private func makeWeb()->WKWebView {
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.allowsInlineMediaPlayback=true
        let page=WKWebView(frame:CGRect(x:0,y:0,width:1180,height:570),configuration:config)
        page.navigationDelegate=self
        page.isUserInteractionEnabled=false
        page.allowsLinkPreview=false
        page.scrollView.contentInsetAdjustmentBehavior = .never
        return page
    }
    @MainActor func check(_ names:[String]) async {
        guard !names.isEmpty else{return}
        try? await Task.sleep(nanoseconds:320_000_000)
        guard !Task.isCancelled else{return}
        let queue=names.filter{cached($0)==nil}.compactMap(ProfileStory.init)
        guard !queue.isEmpty else{return}
        let page=makeWeb()
        web=page
        defer{
            page.stopLoading()
            if web===page {web=nil;target=nil}
        }
        cache=cache.filter{Date().timeIntervalSince($0.value.date)<120}
        var checked=0,active=0,misses=0
        for account in queue {
            guard !Task.isCancelled,web===page else{return}
            target=account
            page.load(URLRequest(url:account.profile.appending(queryItems:[URLQueryItem(name:"hl",value:"en")])))
            var plain=0
            for tick in 0..<19 {
                try? await Task.sleep(nanoseconds:tick<7 ? 100_000_000:205_000_000)
                guard !Task.isCancelled,web===page else{return}
                let state=try? await page.callAsyncJavaScript(ProfileStory.inspect,arguments:["owner":account.id],in:nil,contentWorld:.defaultClient) as? String
                guard !Task.isCancelled,web===page else{return}
                if state=="plain" {plain+=1} else {plain=0}
                if state=="active" || state=="seen" || plain>=3 {
                    let found=state=="active" || state=="seen"
                    let count=try? await page.callAsyncJavaScript(ProfileStory.followers,arguments:["owner":account.id],in:nil,contentWorld:.defaultClient) as? String
                    guard !Task.isCancelled,web===page else{return}
                    cache[account.id]=Check(available:found,seen:state=="seen",followers:count ?? "",date:Date())
                    checked+=1
                    if found {active+=1}
                    #if DEBUG
                    print("QuietGram search story checks",checked,"active",active)
                    #endif
                    break
                }
            }
            page.stopLoading()
            misses = cached(account.id)==nil ? misses+1 : 0
            if misses>=2 {break}
        }
    }
}

@MainActor private final class StoryReadState:ObservableObject {
    static let shared=StoryReadState()
    private let key="qg.slides.read.v1"
    private var log:StoryHistory
    private var ids=[String:[String]]()
    @Published private(set) var seen=Set<String>()
    @Published private(set) var active=Set<String>()
    private init(){
        log=StoryHistory(saved:UserDefaults.standard.dictionary(forKey:key) as? [String:Double] ?? [:])
    }
    func update(_ name:String,_ frames:[ReelDelivery.StoryFrame]){
        let live=frames.filter{Date().timeIntervalSince($0.date)<86400}.map(\.id)
        ids[name]=live
        if live.isEmpty {active.remove(name)}else{active.insert(name)}
        if log.complete(name,live){seen.insert(name)}else{seen.remove(name)}
    }
    func mark(_ name:String,_ frame:ReelDelivery.StoryFrame){
        guard let live=ids[name],live.contains(frame.id),!log.complete(name,[frame.id]) else{return}
        log.record(name,frame.id,until:frame.date.addingTimeInterval(86400))
        UserDefaults.standard.set(log.expires,forKey:key)
        if log.complete(name,live){seen.insert(name)}
    }
}

private struct HomeStoryScreen:View {
    let story:ProfileStory
    let portrait:Data?
    let add:()->Void
    @Environment(\.dismiss) private var dismiss
    @State private var frames=[ReelDelivery.StoryFrame]()
    @State private var fallback=false
    @State private var index=0
    @State private var panel:StoryPanelKind?
    @State private var popover:StoryPopup?
    @State private var viewerFaces=[AccountHit]()
    @State private var toast=""
    @State private var saving=false
    @State private var webLink:URL?
    @State private var drag:CGFloat=0
    @State private var held=false
    @State private var player:AVPlayer?
    @State private var ready=false
    @State private var progress=0.0
    @State private var elapsed=0.0
    @State private var marked:String?
    @State private var lastTick=Date()
    @Environment(\.scenePhase) private var phase
    private var current:ReelDelivery.StoryFrame?{frames.indices.contains(index) ? frames[index]:nil}
    private var paused:Bool {held || drag>0 || panel != nil || popover != nil || saving || phase != .active || fallback}
    private func stop(){player?.pause();player=nil;ready=false;progress=0;elapsed=0}
    private func escape(){webLink=current?.link;stop();fallback=true}
    private func advance(_ delta:Int){
        guard index+delta<frames.count else{stop();dismiss();return}
        stop()
        viewerFaces=[];index=max(0,index+delta)
        if let item=current,item.video {
            let next=AVPlayer(url:item.url)
            player=next
            if !paused {next.play()}
        }
    }
    private func tick(_ now:Date) {
        let dt=max(0,min(0.25,now.timeIntervalSince(lastTick)))
        lastTick=now
        guard let frame=current,!paused else{return}
        if ready,marked != frame.id {
            marked=frame.id
            StoryReadState.shared.mark(story.id,frame)
        }
        if frame.video {
            guard let player,let item=player.currentItem else{return}
            if item.status == .failed {escape();return}
            guard ready else{return}
            let d=item.duration.seconds,t=player.currentTime().seconds
            if d.isFinite && d>0 && t.isFinite {progress=min(1,max(0,t/d))}
        } else if ready {
            elapsed+=dt;progress=min(1,elapsed/5)
            if progress>=1 {advance(1)}
        }
    }
    private func age(_ date:Date)->String{
        let minutes=max(0,Int(Date().timeIntervalSince(date)/60))
        return minutes<1 ? "now":minutes<60 ? "\(minutes)m":"\(minutes/60)h"
    }
    private var header:some View{
        VStack(spacing:2){
            HStack(spacing:2){
                ForEach(frames.indices,id:\.self){i in
                    GeometryReader{g in
                        Capsule().fill(.white.opacity(0.38))
                            .overlay(alignment:.leading){Capsule().fill(.white).frame(width:g.size.width*(i<index ? 1:i==index ? progress:0))}
                    }
                }
            }.frame(height:2).padding(.horizontal,8).padding(.top,8)
            HStack(spacing:7){
                Button{stop();add();dismiss()}label:{
                    Group {
                        if let portrait,let image=CoverPool.image(portrait){Image(uiImage:image).resizable().scaledToFill()}
                        else{Image(systemName:"person.crop.circle.fill").resizable()}
                    }.frame(width:32,height:32).clipShape(Circle())
                        .overlay(alignment:.bottomTrailing){Image(systemName:"plus").font(.system(size:10,weight:.bold)).frame(width:16,height:16).background(Color(white:0.12),in:Circle())}
                        .frame(width:44,height:44)
                }.accessibilityLabel("Add to story")
                Text("Your story").font(.system(size:14,weight:.semibold))
                if let current {Text(age(current.date)).font(.system(size:14)).opacity(0.8)}
                Spacer()
                Button{stop();dismiss()}label:{Image(systemName:"xmark").font(.system(size:23,weight:.light)).frame(width:44,height:44)}.accessibilityLabel("Close")
            }.padding(.leading,6).shadow(radius:4)
        }
    }
    private var link:URL { (fallback ? webLink:current?.link) ?? story.url }
    private func present(_ kind:StoryPanelKind){popover=nil;held=false;panel=kind}
    private func handle(_ action:StoryAction){
        popover=nil
        switch action{
        case .save:
            guard !fallback,let frame=current else{present(.tools(action));return}
            saving=true
            Task{@MainActor in
                defer{saving=false}
                do {try await StoryLocalFile.save(frame);toast="Saved to Photos"}
                catch {toast="Couldn’t save. Check Photos access."}
            }
        case .highlight:present(.highlight)
        case .post:
            if !fallback,let current {present(.post(current))} else {present(.tools(action))}
        case .whatsapp,.facebook:present(.social(action))
        default:present(.tools(action))
        }
    }
    private var footer:some View{
        StoryFooter(faces:viewerFaces,activity:{present(.activity)},share:{popover = .share},
            mention:{present(.mention)},send:{present(.send)},more:{popover = .more})
    }
    @ViewBuilder private func slide(_ item:ReelDelivery.StoryFrame)->some View{
        if item.video,let player {
            MovieLayer(player:player){if player===self.player {ready=true}}
                .onReceive(NotificationCenter.default.publisher(for:.AVPlayerItemDidPlayToEndTime,object:player.currentItem)){note in
                    if let source=note.object as? AVPlayerItem,source===self.player?.currentItem,!paused {advance(1)}
                }
        }else if !item.video{
            AsyncImage(url:item.url){state in
                switch state {
                case .success(let image):image.resizable().scaledToFit().onAppear{ready=true}
                case .failure:Color.clear.onAppear{escape()}
                default:Color.clear
                }
            }
        }
    }
    private var stage:some View{
        GeometryReader{g in
            let w=min(g.size.width,g.size.height*9/16)
            ZStack{
                Color.black
                if fallback {
                    StoryWebFallback(story:story,link:$webLink,paused:panel != nil || popover != nil || phase != .active,close:{dismiss()})
                }else{
                    if let item=current {slide(item).id(item.id)}
                    if !ready {ProgressView().tint(.white)}
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture(coordinateSpace:.local){p in if current != nil {advance(p.x<w*0.33 ? -1:1)}}
                        .onLongPressGesture(minimumDuration:0.18,maximumDistance:22,perform:{},onPressingChanged:{held=$0})
                    if !held {
                        VStack(spacing:0){
                            header.background(LinearGradient(colors:[.black.opacity(0.26),.clear],startPoint:.top,endPoint:.bottom))
                            Spacer()
                            Button("Say something…"){present(.tools(.comment))}
                                .font(.system(size:12)).foregroundStyle(.white.opacity(0.72))
                                .frame(maxWidth:.infinity,minHeight:54,alignment:.leading).padding(.horizontal,12)
                                .background(LinearGradient(colors:[.clear,.black.opacity(0.38)],startPoint:.top,endPoint:.bottom))
                        }
                    }
                }
            }.frame(width:w,height:w*16/9).clipShape(RoundedRectangle(cornerRadius:10))
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
    private var native:some View{
        VStack(spacing:0){
            stage
            footer.opacity(held ? 0:1).disabled(current==nil && !fallback)
        }
        .offset(y:drag)
        .simultaneousGesture(DragGesture(minimumDistance:18).onChanged{v in
            guard panel==nil,popover==nil else{return}
            if v.translation.height>abs(v.translation.width){drag=v.translation.height*0.75}
        }.onEnded{v in
            guard panel==nil,popover==nil else{drag=0;return}
            if drag>75 || (drag>20 && v.predictedEndTranslation.height>220){stop();dismiss()}
            else if v.translation.height < -70 && -v.translation.height>abs(v.translation.width) && (current != nil || fallback) {present(.activity)}
            withAnimation(.easeOut(duration:0.16)){drag=0}
        })
        .overlay(alignment:.bottom){
            if let popover {
                StoryFloatingMenu(kind:popover,choose:handle,close:{self.popover=nil})
                    .transition(.opacity)
            }
            if saving {ProgressView().tint(.white).padding().background(.black.opacity(0.8),in:Circle()).padding(.bottom,100)}
            if !toast.isEmpty {Text(toast).font(.subheadline).padding(12).background(.black.opacity(0.78),in:Capsule()).padding(.bottom,95)}
        }
        .animation(.easeOut(duration:0.14),value:popover)
        .onChange(of:paused){p in if p{player?.pause()}else{player?.play()}}
        .onReceive(Timer.publish(every:1/30,on:.main,in:.common).autoconnect(),perform:tick)
        .task(id:paused ? nil:current?.id ?? "loading"){
            guard !paused else{return}
            let id=current?.id
            try? await Task.sleep(nanoseconds:id==nil ? 5_000_000_000:9_000_000_000)
            if !Task.isCancelled && !ready && current?.id==id && !paused {escape()}
        }
    }
    var body:some View{
        native.foregroundStyle(.white).tint(.white).background(Color(red:0.048,green:0.059,blue:0.068).ignoresSafeArea())
        .environment(\.layoutDirection,.leftToRight).preferredColorScheme(.dark)
        .sheet(item:$panel){kind in
            StoryPresentation(kind:kind,story:story,frames:fallback ? []:frames,index:index,link:link,faces:viewerFaces,
                select:{i in if !fallback,frames.indices.contains(i),i != index {advance(i-index)}},
                viewers:{i,faces in if i==index{viewerFaces=faces}})
                .environment(\.layoutDirection,.leftToRight)
        }
        .task(id:toast){
            if !toast.isEmpty {try? await Task.sleep(nanoseconds:2_200_000_000);if !Task.isCancelled{toast=""}}
        }
        .onDisappear{stop()}
        .task{
            guard story.id==Route.creator,!MetaIdentity.needsRenewal,let identity=MetaIdentity.read() else{escape();return}
            let api=ReelDelivery(identity)
            defer{api.session.finishTasksAndInvalidate()}
            let items=try? await api.currentStories()
            guard !Task.isCancelled,!fallback else{return}
            guard let items,!items.isEmpty else{escape();return}
            StoryReadState.shared.update(story.id,items)
            frames=items;advance(0)
        }
    }
}
// This view is created only after a tap on a marked avatar.
struct ProfileStoryViewer:View {
    let story:ProfileStory
    let fromHome:Bool
    let finished:()->Void
    @StateObject private var page:Browser
    @GestureState private var pull:CGFloat=0
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dismiss) private var dismiss
    init(story:ProfileStory,fromHome:Bool=false,finished:@escaping ()->Void={}) {
        self.finished=finished
        self.fromHome=fromHome
        self.story=story
        _page=StateObject(wrappedValue:Browser(start:story.url,secondary:true))
    }
    var body:some View {
        VStack(spacing:0){
            WebSurface(web:page.web)
                .clipShape(RoundedRectangle(cornerRadius:10))
                .overlay(alignment:.topTrailing){
                    Button{dismiss()}label:{Image(systemName:"xmark").font(.system(size:21,weight:.light)).foregroundStyle(.white).shadow(radius:3).frame(width:44,height:44).background(.black.opacity(0.24),in:Circle())}.accessibilityLabel("Close story").padding(6)
                }
                .overlay {
                    if page.failure != nil {
                        Button("Try again"){page.load(story.url)}.buttonStyle(.borderedProminent)
                    }
                }
        }.background(Color.black.ignoresSafeArea()).environment(\.layoutDirection,.leftToRight)
            .preferredColorScheme(.dark)
            .offset(y:reduce ? 0:pull)
            .animation(reduce || pull>0 ? nil:.spring(response:0.24,dampingFraction:0.85),value:pull)
            .simultaneousGesture(DragGesture(minimumDistance:16)
                .updating($pull){v,state,_ in
                    if v.translation.height>abs(v.translation.width)*1.5 {state=v.translation.height*0.72}
                }
                .onEnded{v in
                    let dy=v.translation.height
                    if dy>abs(v.translation.width)*1.5 && (dy>105 || (dy>38 && v.predictedEndTranslation.height>200)) {dismiss()}
                })
            .onReceive(page.web.publisher(for:\.url).compactMap{$0}.receive(on:RunLoop.main)){url in
                if url.scheme=="https" && !story.contains(url){dismiss()}
            }
            .task{
                while !Task.isCancelled{
                    do{try await Task.sleep(nanoseconds:300_000_000)}catch{return}
                    guard let url=page.web.url,story.contains(url),page.failure==nil else{continue}
                    let result=try? await page.web.callAsyncJavaScript(ProfileStory.atEnd,arguments:["owner":story.id],in:nil,contentWorld:.defaultClient) as? Bool
                    if result==true && !Task.isCancelled {finished();return}
                }
            }
            .onDisappear{page.web.stopLoading();page.web.setAllMediaPlaybackSuspended(true,completionHandler:nil)}
    }
}

// Only mount a second search box for a requested category. This keeps Profiles and its scroll position intact.
private struct SearchResources:View{
    let section:SearchSection
    let query:String
    @StateObject private var directory=AccountDirectory()
    @State private var rows=[SearchResource]()
    @State private var pending=true
    @State private var retry=0
    @State private var selected:SearchResource?
    @State private var ready=false
    @State private var metaUnavailable=false
    @MainActor private func collect(_ term:String,submitted:Bool=false)async{
        if submitted{
            guard let url=SearchSection.keywordURL(term) else{return}
            directory.web.load(URLRequest(url:url))
        }
        var settled=0,stable=0
        for step in 0..<21{
            do{try await Task.sleep(nanoseconds:step<6 ? 85_000_000:200_000_000)}catch{return}
            guard !Task.isCancelled else{return}
            if !submitted{
                let status=try? await directory.web.callAsyncJavaScript(AccountLookup.script,arguments:["term":term],in:nil,contentWorld:.page) as? [String:Any]
                guard !Task.isCancelled else{return}
                guard status?["state"] as? String=="results" else{continue}
                ready=true
            }else{
                guard !directory.web.isLoading,let url=directory.web.url,
                      URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first(where:{$0.name=="q"})?.value==term else{continue}
                ready=true
            }
            settled+=1
            let args:[String:Any]=["term":term,"audio":section == .audio]
            let result=try? await directory.web.callAsyncJavaScript(SearchResource.script,arguments:args,in:nil,contentWorld:.page) as? [[String]]
            guard !Task.isCancelled else{return}
            var ids=Set(rows.map(\.id))
            let additions=(result ?? []).compactMap{SearchResource($0,section:section,term:query)}.filter{ids.insert($0.id).inserted}
            if !additions.isEmpty{rows+=additions;pending=false;stable=0}
            else{stable+=1}
            if !rows.isEmpty && stable>=3{return}
            if settled>=11 && rows.isEmpty{return}
        }
    }
    @MainActor private func find()async{
        pending=true;rows=[];ready=false;metaUnavailable=false
        let term=section.term(query)
        guard !term.isEmpty else{ready=true;pending=false;return}
        directory.reload()
        await collect(term)
        guard !Task.isCancelled,rows.isEmpty else{return}
        if section == .audio {
            // A results page can have an Audio tab even when the suggestion drawer has only profiles.
            await collect(term,submitted:true)
        }else if let tag=SearchResource.tag(term){
            await collect(tag)
            guard !Task.isCancelled,rows.isEmpty else{return}
            if let identity=MetaIdentity.read(){
                let api=ReelDelivery(identity)
                defer{api.session.finishTasksAndInvalidate()}
                do{
                    let found=try await api.lookupTag(tag)
                    guard !Task.isCancelled else{return}
                    ready=true
                    if let found{rows=[found]}
                }catch{if !Task.isCancelled{metaUnavailable=true}}
            }else{metaUnavailable=true}
        }
        if !Task.isCancelled{pending=false}
    }
    private var absence:String{
        if section == .audio{return "No matching audio was available through Instagram web. The app may have more results."}
        if metaUnavailable{return "No tags were returned. The connected Meta account couldn’t verify this tag."}
        return ready ? "No matching tags found.":"Instagram search is unavailable."
    }
    @ViewBuilder private func cover(_ row:SearchResource)->some View{
        if section == .tags{
            Text("#").font(.system(size:25,weight:.medium)).frame(width:44,height:44).overlay(Circle().strokeBorder(.primary.opacity(0.12)))
        }else{
            AsyncImage(url:row.image){img in img.resizable().scaledToFill()}placeholder:{
                Image(systemName:"music.note").font(.system(size:21,weight:.bold)).foregroundStyle(.secondary)
            }.frame(width:44,height:44).clipShape(RoundedRectangle(cornerRadius:4))
                .overlay(RoundedRectangle(cornerRadius:4).strokeBorder(.primary.opacity(0.15)))
        }
    }
    var body:some View{
        ScrollView{
            LazyVStack(alignment:.leading,spacing:0){
                if pending{SearchPlaceholders(square:section == .audio)}
                else if rows.isEmpty{
                    VStack(spacing:14){
                        Image(systemName:section == .tags ? "number":"music.note").font(.system(size:30))
                        Text(absence)
                            .font(.system(size:15)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button("Try again"){retry+=1}.font(.system(size:15,weight:.semibold)).foregroundStyle(.blue)
                    }.frame(maxWidth:.infinity).padding(.top,64)
                }else{
                    ForEach(rows){row in
                        Button{selected=row}label:{
                            HStack(spacing:12){
                                cover(row)
                                VStack(alignment:.leading,spacing:2){
                                    Text(row.title).font(.system(size:15,weight:.semibold)).lineLimit(1)
                                    if !row.subtitle.isEmpty{Text(row.subtitle).font(.system(size:13)).foregroundStyle(.secondary).lineLimit(1)}
                                }
                                Spacer(minLength:0)
                            }.frame(minHeight:58).contentShape(Rectangle())
                        }.buttonStyle(TouchStyle())
                    }
                }
            }.padding(.horizontal,16)
        }.background{
            GeometryReader{_ in
                WebSurface(web:directory.web).frame(width:1180,height:920).opacity(0.001).allowsHitTesting(false).accessibilityHidden(true)
            }.clipped()
        }.task(id:retry){await find()}
        .onDisappear{directory.web.stopLoading();directory.web.pauseAllMediaPlayback()}
        .confirmationDialog(selected?.title ?? "",isPresented:Binding(get:{selected != nil},set:{if !$0{selected=nil}}),titleVisibility:.visible,presenting:selected){row in
            Button(section == .tags ? "Copy hashtag":"Copy audio name"){UIPasteboard.general.string=row.title}
            if let url=row.url{Button("Copy link"){UIPasteboard.general.url=url}}
            Button("Cancel",role:.cancel){}
        }
    }
}

private struct SearchPlaceholders:View{
    var square=false
    var body:some View{
        VStack(alignment:.leading,spacing:0){
            ForEach(0..<13,id:\.self){_ in
                HStack(spacing:12){
                    RoundedRectangle(cornerRadius:square ? 4:22).frame(width:44,height:44)
                    VStack(alignment:.leading,spacing:6){
                        Capsule().frame(width:160,height:10)
                        Capsule().frame(width:120,height:10)
                    }
                }.frame(height:58)
            }
        }.foregroundStyle(Color(uiColor:.secondarySystemBackground)).accessibilityElement(children:.ignore).accessibilityLabel("Searching")
    }
}

private struct AccountSearch:View {
    let browser:Browser
    let visible:Bool
    @Environment(\.scenePhase) private var phase
    @StateObject private var indicators=StoryIndicators()
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var onScreen=Set<String>()
    @State private var story:ProfileStory?
    @State private var openedStory:String?
    @State private var finishedStory=false
    private var candidates:[String] {
        guard visible,(!expandedResults || section == .profiles),phase == .active,story==nil,query.isEmpty || !searching else{return []}
        return Array((query.isEmpty ? recent:shown).lazy.map(\.id).filter{onScreen.contains($0)}.prefix(10))
    }
    private func tapPhoto(_ hit:AccountHit){
        guard indicators.available(hit.id),let destination=ProfileStory(hit.id) else{open(hit);return}
        editing=false
        remember([SearchVisit.account(hit)]+visits)
        finishedStory=false;openedStory=hit.id
        story=destination
    }
    let cancel:()->Void
    @State private var input=""
    @State private var hits:[AccountHit]=[]
    @State private var busy=false
    @FocusState private var editing:Bool
    @ObservedObject var directory:AccountDirectory
    @State private var unavailable=false
    @State private var retry=0
    @State private var completed=""
    @State private var expandedResults=false
    @Namespace private var underline
    @State private var section=SearchSection.profiles
    @State private var clearAll=false
    @State private var seeRecent=false
    @State private var fetchingMore=false
    private var canPage:Bool{
        visible && section == .profiles && expandedResults && !searching && !profileQuery.isEmpty && !unavailable
    }
    @MainActor private func nextResults()async{
        guard canPage,hits.count<AccountLookup.profileLimit else{return}
        let term=profileQuery
        fetchingMore=true
        defer{if !Task.isCancelled{fetchingMore=false}}
        while !Task.isCancelled && canPage && term==profileQuery && hits.count<AccountLookup.profileLimit{
            let next=await directory.more(term,existing:hits)
            guard !Task.isCancelled,canPage,term==profileQuery,next.count>hits.count else{return}
            hits=next
        }
    }
    private var query:String {AccountLookup.term(input)}
    private var profileQuery:String {String(query.drop(while:{$0=="#"}))}
    private var shown:[AccountHit] {profileQuery.isEmpty ? []:AccountLookup.profiles(hits,recent,term:profileQuery)}
    private var searching:Bool {busy || completed != query}
    @State private var store:SearchHistory?
    @State private var visits:[SearchVisit]=[]
    private var recent:[AccountHit]{SearchHistory.unique(visits.compactMap(\.account))}
    @State private var failedSave=false
    @State private var edited=false
    private func remember(_ next:[SearchVisit]) {
        edited=true
        visits=SearchVisit.unique(next)
        guard let store else{return}
        do{try store.saveVisits(visits);failedSave=false}catch{failedSave=true}
    }
    private static let previous = #"""
    if(location.origin!=='https://www.instagram.com'||!/^\/(explore|search)(\/|$)/.test(location.pathname))return [];
    if(document.querySelector('input[type="search"],input[placeholder*="Search" i],input[placeholder*="חיפוש"]')?.value)return [];
    const heading=/^(recent|recent searches|אחרונים|חיפושים אחרונים|חיפושים קודמים|לאחרונה)$/i;
    const label=n=>n.textContent.trim().replace(/[\u200b\u200e\u200f]/g,'');
    const title=Array.from(document.querySelectorAll('h1,h2,h3,h4,span,[role="heading"]')).find(n=>heading.test(label(n)));
    if(!title)return [];
    for(let root=title.parentElement;root && root!==document.body;root=root.parentElement){
      if(root.querySelector('nav,[data-quiet-dock],article,video'))break;
      const out=[];
      for(const node of root.querySelectorAll('h1,h2,h3,h4,span,[role="heading"],a[href]')){
        if(!(title.compareDocumentPosition(node)&Node.DOCUMENT_POSITION_FOLLOWING))continue;
        if(/^(suggested|suggested for you|discover people|recommendations|הצעות|מומלצים|הצעות עבורך)/i.test(label(node)))break;
        if(node.tagName!=='A'||node.origin!==location.origin||!/^\/[\w.]{1,30}\/?$/.test(node.pathname))continue;
        const id=node.pathname.split('/')[1].toLowerCase(),img=node.querySelector('img');
        const parts=Array.from(node.querySelectorAll('span')).filter(x=>!x.childElementCount).map(label);
        if(!img || !parts.some(x=>x.toLowerCase()===id))continue;
        out.push([id,parts.find(x=>x&&x.toLowerCase()!==id)||'',img.currentSrc||img.src||'']);
      }
      if(out.length)return out.slice(0,30);
    }
    return [];
    """#
    @MainActor private func restore() async {
        for _ in 0..<16 {
            guard !Task.isCancelled else{return}
            if browser.web.url==nil {try? await Task.sleep(nanoseconds:85_000_000);continue}
            guard PersonalSurface(browser.web.url) == .search else{return}
            if store==nil,let path=try? await browser.web.evaluateJavaScript("window.quietTarget?.('profile')?.[1]") as? String,
               let disk=SearchHistory(profile:path),!Task.isCancelled {
                store=disk
                let saved=await Task.detached(priority:.userInitiated){disk.loadVisits()}.value
                guard !Task.isCancelled else{return}
                if edited {remember(visits+(saved ?? []));return}
                if let saved {visits=saved;return}
            }
            if store != nil && (!query.isEmpty || edited){return}
            if let store,!edited,query.isEmpty,
               let rows=try? await browser.web.callAsyncJavaScript(Self.previous,arguments:[:],in:nil,contentWorld:.defaultClient) as? [[String]],
               !Task.isCancelled,!edited,query.isEmpty,!rows.isEmpty {
                let found=rows.filter{$0.count==3}.map{AccountHit(id:$0[0],name:$0[1],picture:PersonalSurface.media($0[2]))}
                visits=SearchHistory.unique(found).map(SearchVisit.account)
                if !visits.isEmpty {try? store.saveVisits(visits);return}
            }
            try? await Task.sleep(nanoseconds:350_000_000)
        }
    }
    private func open(_ hit:AccountHit){
        guard let url=PersonalSurface.account(hit.id) else{return}
        editing=false
        remember([SearchVisit.account(hit)]+visits)
        browser.load(url)
    }
    @MainActor private func find() async {
        let term=query,lookup=profileQuery
        fetchingMore=false
        busy = !term.isEmpty;unavailable=false;completed="";hits=[]
        guard !lookup.isEmpty else{hits=[];busy=false;completed=term;return}
        guard visible else{return}
        #if DEBUG
        let began=ProcessInfo.processInfo.systemUptime
        #endif
        if let cached=directory.results.hits(for:lookup) {
            #if DEBUG
            print("QG search memory hit")
            #endif
            hits=Array(cached.prefix(AccountLookup.profileLimit));completed=term;busy=false;return
        }
        try? await Task.sleep(nanoseconds:105_000_000)
        guard !Task.isCancelled else{return}
        let result=await directory.search(lookup)
        guard !Task.isCancelled,query==term else{return}
        hits=Array((result ?? []).prefix(AccountLookup.profileLimit));completed=term;unavailable=result==nil;busy=false
        #if DEBUG
        print("QG search ms", Int((ProcessInfo.processInfo.systemUptime-began)*1000))
        #endif
    }
    private func submit(_ saved:String?=nil){
        let term=AccountLookup.term(saved ?? input)
        guard !term.isEmpty else{return}
        editing=false;seeRecent=false
        if let saved{input=saved}
        let best=completed==term && !term.hasPrefix("#") ? shown.first:nil
        let visit=SearchVisit(text:term,account:best ?? visits.first(where:{$0.text==term})?.account)
        remember([visit]+visits)
        section=term.hasPrefix("#") ? .tags:.profiles
        expandedResults=true
    }
    private func editSearch(){
        expandedResults=false;seeRecent=false;section = .profiles
        editing=true
    }
    private func back(){
        editing=false;expandedResults=false;seeRecent=false
        section = .profiles;input=""
    }
    private var direct:AccountHit? {
        guard let url=PersonalSurface.account(query) else{return nil}
        return AccountHit(id:url.lastPathComponent,name:"Open profile",picture:nil)
    }
    private func avatar(_ hit:AccountHit)->some View{
        let hasStory=indicators.available(hit.id)
        return Button{tapPhoto(hit)}label:{
            ZStack{
                AsyncImage(url:hit.picture){img in img.resizable().scaledToFill()}placeholder:{
                    Image(systemName:"person.crop.circle.fill").resizable().foregroundStyle(Color(uiColor:.tertiaryLabel))
                }.frame(width:44,height:44).clipShape(Circle())
                if hasStory && indicators.watched(hit.id){
                    Circle().strokeBorder(Color(uiColor:.systemGray4),lineWidth:1.6)
                }else if hasStory{
                    Circle().strokeBorder(LinearGradient(colors:[.yellow,.orange,.red,.pink,.purple],startPoint:.bottomLeading,endPoint:.topTrailing),lineWidth:2.3)
                }
            }.frame(width:54,height:54).contentShape(Circle()).animation(reduce ? nil:.easeOut(duration:0.18),value:hasStory)
        }.buttonStyle(TouchStyle(compact:true)).accessibilityLabel((hasStory ? "View story for ":"Open profile for ")+hit.id)
            .onAppear{onScreen.insert(hit.id)}.onDisappear{onScreen.remove(hit.id)}
    }
    private func summary(_ title:String,_ detail:String,verified:Bool)->some View{
        VStack(alignment:.leading,spacing:1){
            HStack(spacing:4){
                Text(title).font(.system(size:15,weight:.semibold)).lineLimit(1)
                if verified{
                    Image(systemName:"checkmark.seal.fill").symbolRenderingMode(.palette)
                        .foregroundStyle(.white,Color(red:0,green:0.58,blue:0.96))
                        .font(.system(size:10)).accessibilityLabel("Verified")
                }
            }
            if !detail.isEmpty{Text(detail).font(.system(size:13)).foregroundStyle(.secondary).lineLimit(1)}
        }.frame(maxWidth:.infinity,minHeight:58,alignment:.leading).contentShape(Rectangle())
    }
    private func row(_ hit:AccountHit)->some View{
        HStack(spacing:9){
            avatar(hit)
            Button{open(hit)}label:{summary(hit.id,indicators.subtitle(hit),verified:hit.verified==true)}
                .buttonStyle(TouchStyle())
        }.padding(.leading,-5)
    }
    private func termRow(_ term:String,account:AccountHit?,history:Bool)->some View{
        HStack(spacing:6){
            Button{submit(term)}label:{
                HStack(spacing:14){
                    Image(systemName:history ? "clock":"magnifyingglass").font(.system(size:19,weight:.medium))
                        .frame(width:44,height:44).overlay(Circle().strokeBorder(.primary.opacity(0.1),lineWidth:0.8))
                    let subtitle=account.map{indicators.subtitle(AccountHit(id:$0.id,name:$0.id,picture:nil))} ?? ""
                    summary(term,subtitle,verified:account?.verified==true)
                }.contentShape(Rectangle())
            }.buttonStyle(TouchStyle())
            if let account{avatar(account)}
        }
    }
    @ViewBuilder private var historyRows:some View{
        if failedSave{Text("Couldn’t save recent searches on this iPhone.").font(.footnote).foregroundStyle(.secondary)}
        if !visits.isEmpty{
            HStack{
                Text(seeRecent ? "Recent searches":"Recent").font(.system(size:16,weight:.bold))
                Spacer()
                Button(seeRecent ? "Clear all":"See all"){
                    if seeRecent{clearAll=true}else{editing=false;seeRecent=true}
                }.font(.system(size:14,weight:.semibold)).foregroundStyle(Color(red:0.25,green:0.28,blue:0.95))
            }.frame(height:48)
            ForEach(visits.prefix(seeRecent ? 30:6)){visit in
                HStack(spacing:0){
                    if let term=visit.text{termRow(term,account:visit.account,history:true)}
                    else if let hit=visit.account{row(hit)}
                    Button{remember(visits.filter{$0.id != visit.id})}label:{
                        Image(systemName:"xmark").font(.system(size:13,weight:.light)).foregroundStyle(.secondary).frame(width:36,height:44).contentShape(Rectangle())
                    }.accessibilityLabel("Remove from recent searches")
                }.padding(.trailing,-12)
            }
        }else{
            Text("No recent searches").font(.system(size:15)).foregroundStyle(.secondary)
                .frame(maxWidth:.infinity).padding(.top,64)
        }
    }
    @ViewBuilder private func matchRows(_ matches:[AccountHit])->some View{
        if !expandedResults{
            let last=visits.first{$0.text==query}
            termRow(query,account:last?.account ?? matches.first(where:{$0.id==query}),history:last != nil)
        }
        ForEach(matches.prefix(AccountLookup.profileLimit)){hit in row(hit)}
        if !searching && !matches.isEmpty{
            if !expandedResults{
                Button("See all results for “"+input+"”"){submit()}
                    .foregroundStyle(.blue).frame(maxWidth:.infinity,minHeight:50)
            }else if fetchingMore{ProgressView().frame(maxWidth:.infinity,minHeight:44)}
        }
        if searching && matches.isEmpty{SearchPlaceholders()}
        if !searching && (matches.isEmpty || unavailable){
            Text(unavailable ? "Instagram search is unavailable." : "No matching accounts found.")
                .foregroundStyle(.secondary).font(.subheadline).padding(.vertical,8)
            Button("Try again"){directory.reload();retry+=1}.foregroundStyle(.blue)
        }
        if let direct,!searching,matches.isEmpty{
            Button{open(direct)}label:{Label("Go directly to @"+direct.id,systemImage:"arrow.up.right").font(.subheadline.weight(.medium)).padding(.vertical,14)}.foregroundStyle(.blue)
        }
    }
    private var accountList:some View{
        ScrollView{
            LazyVStack(alignment:.leading,spacing:0){
                if query.isEmpty{historyRows}else if query.hasPrefix("#") && !expandedResults{termRow(query,account:nil,history:false)}else{matchRows(shown)}
            }.padding(.horizontal,16).padding(.top,query.isEmpty ? 6:0).padding(.bottom,expandedResults ? 16:88)
        }.scrollDismissesKeyboard(.interactively)
        .id(query+String(expandedResults)+String(seeRecent))
    }
    private var tabs:some View{
        HStack(spacing:0){
            ForEach(SearchSection.allCases){value in
                Button{section=value}label:{
                    Text(value.rawValue).font(.system(size:14,weight:.semibold))
                        .foregroundStyle(value==section ? Color.primary:Color.secondary)
                        .frame(maxWidth:.infinity).frame(height:42).contentShape(Rectangle())
                        .overlay(alignment:.bottom){
                            if value==section{
                                Rectangle().frame(height:2).padding(.horizontal,9)
                                    .matchedGeometryEffect(id:"bar",in:underline)
                            }
                        }
                }.accessibilityAddTraits(value==section ? .isSelected:[])
            }
        }.animation(reduce ? nil:.easeInOut(duration:0.18),value:section)
    }
    private var searchBar:some View{
        HStack(spacing:expandedResults ? 8:12){
            if expandedResults || seeRecent{
                Button{back()}label:{
                    Image(systemName:"chevron.left").font(.system(size:21,weight:.light)).frame(width:44,height:44).modifier(DockGlass())
                }.accessibilityLabel("Back")
            }
            HStack(spacing:7){
                Image(systemName:"magnifyingglass").font(.system(size:14,weight:.medium)).foregroundStyle(.secondary)
                TextField("Search",text:$input).font(.system(size:17)).focused($editing).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .submitLabel(.search).onSubmit{submit()}
                if !input.isEmpty && !expandedResults{
                    Button{input="";editSearch()}label:{
                        Image(systemName:"xmark.circle.fill").font(.system(size:17)).foregroundStyle(.tertiary)
                            .frame(width:42,height:44).contentShape(Rectangle())
                    }.accessibilityLabel("Clear")
                }
            }.padding(.leading,16).padding(.trailing,input.isEmpty || expandedResults ? 12:0).frame(height:44)
                .background(Color(uiColor:.secondarySystemBackground),in:Capsule())
                .contentShape(Capsule()).onTapGesture{editSearch()}
            if !expandedResults && !seeRecent{
                Button{guard visible else{return};editing=false;cancel()}label:{
                    Text("Cancel").font(.system(size:17)).padding(.horizontal,15).frame(height:44).modifier(DockGlass())
                }.buttonStyle(TouchStyle(compact:true))
            }
        }.padding(.leading,16).padding(.trailing,expandedResults ? 34:12).padding(.vertical,expandedResults ? 4:8)
    }
    private var searchPage:some View{
        VStack(spacing:0){
            searchBar
            if expandedResults{tabs}
            Divider().opacity(0.42)
            Group{
                if expandedResults && section != .profiles && visible{
                    SearchResources(section:section,query:query).id(section.rawValue+query)
                }else{accountList}
            }.simultaneousGesture(DragGesture(minimumDistance:30).onEnded{drag in
                guard expandedResults,abs(drag.translation.width)>65,abs(drag.translation.width)>abs(drag.translation.height)*1.6,
                      let idx=SearchSection.allCases.firstIndex(of:section) else{return}
                let next=idx+(drag.translation.width<0 ? 1:-1)
                if next<0{back()}else if next<SearchSection.allCases.count{section=SearchSection.allCases[next]}
            })
        }.background(Color(uiColor:.systemBackground))
            .background {
                GeometryReader{_ in
                    if let probe=indicators.web {
                        WebSurface(web:probe).id(ObjectIdentifier(probe)).frame(width:1180,height:570)
                            .opacity(0.001).allowsHitTesting(false).accessibilityHidden(true)
                    }
                    WebSurface(web:directory.web).frame(width:1180,height:920).opacity(0.001)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }.clipped()
            }.buttonStyle(.plain)
            .environment(\.layoutDirection,.leftToRight)
    }
    private var pageKey:String{canPage ? "profiles/"+profileQuery:"idle"}
    var body:some View {
        searchPage
            .task(id:visible){if visible && directory.web.url==nil && !directory.web.isLoading {directory.reload()}}
            .task(id:(visible ? "on":"off")+String(retry)+"/"+query){await find()}.task{await restore()}
            .task(id:candidates){await indicators.check(candidates)}
            .task(id:pageKey){fetchingMore=false;await nextResults()}
            .onReceive(browser.reselect){ if visible && $0 == .search {editSearch()} }
            .onChange(of:editing){value in if value && (expandedResults || seeRecent){editSearch()}}
            .onChange(of:expandedResults || seeRecent){browser.fullSearch=$0}
            .onChange(of:completed){value in
                guard !value.isEmpty,!value.hasPrefix("#"),expandedResults,value==query,let first=shown.first,
                      visits.first?.text==value,visits.first?.account != first else{return}
                remember([SearchVisit(text:value,account:first)]+visits)
            }
            .confirmationDialog("Clear recent searches on this iPhone?",isPresented:$clearAll,titleVisibility:.visible){
                Button("Clear all",role:.destructive){remember([]);seeRecent=false;directory.results=SearchMemo()}
                Button("Cancel",role:.cancel){}
            }
            .onChange(of:visible){ if !$0 {editing=false} }
            .fullScreenCover(item:$story,onDismiss:{
                if let openedStory {indicators.reviewed(openedStory,finished:finishedStory)}
                openedStory=nil
            }){item in ProfileStoryViewer(story:item,finished:{finishedStory=true})}
            .onDisappear{directory.web.stopLoading();browser.fullSearch=false}
    }
}

struct PersonalPost:Identifiable {
    let code:String
    let image:URL?
    let clip:CreatorClip?
    let caption:String
    var id:String {code}
    var url:URL {Route.home.appendingPathComponent("reel").appendingPathComponent(code,isDirectory:true)}
}

private struct VideoPositions:PreferenceKey {
    static let defaultValue=[String:CGFloat]()
    static func reduce(value:inout [String:CGFloat],nextValue:()->[String:CGFloat]){
        value.merge(nextValue()){_,fresh in fresh}
    }
}

// One read-only player for the centered post. All other rows are still covers.
private final class InlineClipPlayer:NSObject,ObservableObject,WKNavigationDelegate {
    let web:WKWebView
    @Published var ready=false
    @Published var failed=false
    @Published var paused=false
    private var code=""
    private var requested=false
    override init(){
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback=true
        config.mediaTypesRequiringUserActionForPlayback=[]
        config.allowsPictureInPictureMediaPlayback=false
        let hide = #"""
        (() => {
          const style=document.createElement('style');
          style.textContent='html,body{background:black!important;overflow:hidden!important} body *{visibility:hidden!important} body video[data-own-playing]{visibility:visible!important;display:block!important;position:fixed!important;inset:0!important;width:100vw!important;height:100vh!important;max-height:none!important;max-width:none!important;object-fit:cover!important;transform:none!important;z-index:2147483647!important} [data-own-parent]{transform:none!important;contain:none!important;filter:none!important;clip-path:none!important;overflow:visible!important;opacity:1!important}';
          const install=()=>{if(document.documentElement && !style.isConnected)document.documentElement.appendChild(style)};
          install();
          new MutationObserver(install).observe(document,{childList:true,subtree:true});
          document.addEventListener('play',e=>{if(e.target.tagName==='VIDEO' && !e.target.hasAttribute('data-own-playing')){e.target.muted=true;e.target.pause()}},true);
        })()
        """#
        config.userContentController.addUserScript(WKUserScript(source:hide,injectionTime:.atDocumentStart,forMainFrameOnly:true))
        web=WKWebView(frame:.zero,configuration:config)
        super.init()
        web.navigationDelegate=self
        web.isUserInteractionEnabled=false
        web.scrollView.isScrollEnabled=false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.isOpaque=false
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
        guard action.targetFrame?.isMainFrame==true,let url=action.request.url,Route(url) == .reel(code) else{decisionHandler(.cancel);return}
        decisionHandler(.allow)
    }
    private static let prepare = #"""
    const parts=location.pathname.split('/').filter(Boolean);
    if(location.origin!=='https://www.instagram.com'||parts.at(-1)!==code||!['reel','reels'].includes(parts.at(-2)))return false;
    const area=v=>{const b=v.getBoundingClientRect();return Math.max(0,Math.min(innerHeight,b.bottom)-Math.max(0,b.top))*Math.max(0,Math.min(innerWidth,b.right)-Math.max(0,b.left))};
    const list=[...document.querySelectorAll('video')].filter(v=>!v.closest('aside,[role="dialog"]') && area(v)>0).sort((a,b)=>area(b)-area(a));
    const v=list[0];if(!v)return false;
    const article=v.closest('article,[role="article"]');
    if(article){
      const link=article.querySelector('a[href*="/reel/"]');
      if(link && link.pathname.split('/').filter(Boolean).at(-1)!==code)return false;
    }
    if(!v.hasAttribute('data-own-playing')){
      for(const other of document.querySelectorAll('video')){other.pause();other.muted=true;other.removeAttribute('data-own-playing')}
      v.setAttribute('data-own-playing','');
      for(let n=v.parentElement;n && n!==document.documentElement;n=n.parentElement)n.setAttribute('data-own-parent','');
      v.playsInline=true;v.loop=true;v.muted=true;v.controls=false;
    }
    if(v.paused)v.play().catch(()=>{});
    return !v.paused && v.readyState>=2 && v.videoWidth>0 && v.currentTime>0;
    """#
    @MainActor func start(_ post:PersonalPost) async {
        code=post.code
        // Skip cells scrolling past the center. Poll more often during first paint.

        guard !Task.isCancelled else{return}
        let start=ProcessInfo.processInfo.systemUptime
        if !requested {web.load(URLRequest(url:post.url));requested=true}
        for tick in 0..<39 {
            try? await Task.sleep(nanoseconds:tick<12 ? 110_000_000:350_000_000)
            guard !Task.isCancelled else{return}
            let ok=try? await web.callAsyncJavaScript(Self.prepare,arguments:["code":code],in:nil,contentWorld:.defaultClient) as? Bool
            guard !Task.isCancelled else{return}
            if ok==true {
                ready=true
                #if DEBUG
                print("QuietGram inline video playing ms",Int((ProcessInfo.processInfo.systemUptime-start)*1000))
                #endif
                return
            }
        }
        failed=true;stop()
        #if DEBUG
        print("QuietGram inline video unavailable")
        #endif
    }
    func stop(){
        requested=false
        web.stopLoading()
        web.setAllMediaPlaybackSuspended(true,completionHandler:nil)
    }
    func update(muted:Bool){
        guard ready else{return}
        let command=paused ? "v.pause()":"v.play().catch(()=>{})"
        web.evaluateJavaScript("(()=>{const v=document.querySelector('video[data-own-playing]');if(v){v.muted=\(muted); \(command)}})()",completionHandler:nil)
    }
}
// Store only verified, short-lived Instagram media addresses in memory.
// A missing or expired address falls back to the original embedded player.
@MainActor enum MovieLinks {
    static private var urls=[String:URL]()
    static private var expiry=Date.distantPast
    static private var loading:Task<Void,Never>?
    static private var verified:MetaIdentity?
    static private var checking:Task<Bool,Never>?
    static private var generation=0
    static private var prepared:(code:String,url:URL,player:AVPlayer)?
    static private var release:Task<Void,Never>?
    static func discardPrepared(){
        release?.cancel();release=nil
        prepared?.player.replaceCurrentItem(with:nil);prepared=nil
    }
    static func makePlayer(_ url:URL)->AVPlayer {
        let item=AVPlayerItem(url:url)
        item.preferredForwardBufferDuration=2
        let player=AVPlayer(playerItem:item)
        player.isMuted=true;player.actionAtItemEnd = .pause
        return player
    }
    // Buffer a single shared video silently. It is never attached to a view or
    // played until the owner's active home tab actually displays this clip.
    static func prepare(_ code:String,url:URL){
        guard prepared==nil,UIApplication.shared.applicationState == .active,
              !ProcessInfo.processInfo.isLowPowerModeEnabled else{return}
        let player=makePlayer(url)
        prepared=(code,url,player)
        release=Task{
            try? await Task.sleep(nanoseconds:12_000_000_000)
            if !Task.isCancelled {discardPrepared()}
        }
    }
    static func take(_ code:String,url:URL)->AVPlayer {
        guard let held=prepared,held.code==code,held.url==url,held.player.status != .failed else{
            discardPrepared()
            return makePlayer(url)
        }
        prepared=nil;release?.cancel();release=nil
        print("QG reuse prepared reel")
        return held.player
    }
    static let updated=PassthroughSubject<Void,Never>()
    static func restore() async ->Bool {
        if verified != nil && !MetaIdentity.needsRenewal {return true}
        if let checking {return await checking.value}
        let stamp=generation
        let job=Task { @MainActor () -> Bool in
            guard let identity=await Task.detached(priority:.userInitiated,operation:{MetaIdentity.read()}).value,
                  !Task.isCancelled,!MetaIdentity.needsRenewal else{return false}
            let api=ReelDelivery(identity)
            defer{api.session.finishTasksAndInvalidate()}
            do {
                let links=try await api.verifiedPlayback()
                guard !Task.isCancelled,stamp==generation else{return false}
                verified=identity
                if let links,!links.isEmpty {accept(links)}
                else {warm(identity)}
                return true
            }catch{return false}
        }
        checking=job
        let result=await job.value
        if stamp==generation {checking=nil}
        return result
    }
    static func reset(){
        discardPrepared();generation+=1;checking?.cancel();checking=nil
        loading?.cancel();loading=nil;urls.removeAll();expiry = .distantPast;verified=nil
    }
    static func warm(_ account:MetaIdentity){
        if let verified,(verified.token != account.token || verified.account != account.account) {reset()}
        verified=account
        guard loading==nil,expiry<=Date(),!MetaIdentity.needsRenewal else{return}
        loading=Task {
            let api=ReelDelivery(account)
            defer{api.session.finishTasksAndInvalidate()}
            let found=(try? await api.playbackLinks()) ?? [:]
            guard !Task.isCancelled else{return}
            loading=nil
            if found.isEmpty && !urls.isEmpty {expiry=Date().addingTimeInterval(45);return}
            accept(found)
        }
    }
    private static func accept(_ found:[String:URL]){
        urls=found
        expiry=Date().addingTimeInterval(found.isEmpty ? 90:600)
        updated.send()
        print("QG video links available \(found.count)")
    }
    static var pending:Bool {loading != nil || checking != nil}
    static func url(_ code:String)->URL? {
        guard let verified,!MetaIdentity.needsRenewal else{return nil}
        if expiry<=Date(){warm(verified);return urls[code]}
        return urls[code]
    }
    static func reject(_ code:String,url:URL) {
        if urls[code]==url {urls[code]=nil}
    }
}

// The same JPEG can appear in many redraws of the grid and the feed.
enum CoverPool {
    static let shared:NSCache<NSData,UIImage> = {
        let c=NSCache<NSData,UIImage>()
        c.countLimit=90;c.totalCostLimit=22*1024*1024
        return c
    }()
    static func image(_ data:Data)->UIImage? {
        let key=data as NSData
        if let image=shared.object(forKey:key){return image}
        guard let image=UIImage(data:data) else{return nil}
        let bytes=Int(image.size.width*image.size.height*4)+data.count
        shared.setObject(image,forKey:key,cost:bytes)
        return image
    }
}

private struct MovieLayer:UIViewRepresentable {
    final class Surface:UIView {
        override class var layerClass:AnyClass {AVPlayerLayer.self}
        var video:AVPlayerLayer {layer as! AVPlayerLayer}
    }
    let player:AVPlayer
    let painted:()->Void
    final class Coordinator {var observation:NSKeyValueObservation?}
    func makeCoordinator()->Coordinator{Coordinator()}
    func makeUIView(context:Context)->Surface{
        let view=Surface()
        view.isUserInteractionEnabled=false
        view.video.videoGravity = .resizeAspectFill
        view.video.player=player
        context.coordinator.observation=view.video.observe(\.isReadyForDisplay,options:[.initial,.new]){ layer,_ in
            if layer.isReadyForDisplay {DispatchQueue.main.async {painted()}}
        }
        return view
    }
    func updateUIView(_ view:Surface,context:Context){}
    static func dismantleUIView(_ view:Surface,coordinator:Coordinator){
        coordinator.observation=nil;view.video.player=nil
    }
}

@MainActor private final class MovieSession:ObservableObject {
    @Published var av:AVPlayer?
    @Published var embedded:InlineClipPlayer?
    @Published var painted=false
    @Published var paused=false
    private var current:URL?
    private var end:AnyCancellable?
    private var error:AnyCancellable?
    private var status:NSKeyValueObservation?
    private var started=0.0
    private var visible=false
    private var muted=true
    private var fallback=false
    func paint(){
        guard av != nil,!painted else{return}
        painted=true
        print("QG native first frame ms \(Int((ProcessInfo.processInfo.systemUptime-started)*1000))")
        update(muted)
    }
    func update(_ silent:Bool){
        muted=silent
        guard visible,let av else{return}
        av.isMuted=silent || !painted
        if paused {av.pause()}else if av.rate==0 {
            if !painted && av.currentItem?.status == .readyToPlay {av.playImmediately(atRate:1)}
            else {av.play()}
        }
    }
    func hide(){
        visible=false
        av?.pause()
        embedded?.web.setAllMediaPlaybackSuspended(true,completionHandler:nil)
    }
    func stop(){
        hide();end=nil;error=nil;status=nil
        embedded?.stop();embedded=nil
        av?.replaceCurrentItem(with:nil);av=nil;current=nil;painted=false
    }
    private func useWeb(_ post:PersonalPost){
        guard !fallback else{return}
        #if DEBUG
        print("QG embedded fallback",current==nil ? "no link":"stream failed")
        #endif
        if let current {MovieLinks.reject(post.code,url:current)}
        fallback=true
        status=nil;end=nil;error=nil;av?.pause();av=nil;painted=false
        embedded=InlineClipPlayer()
    }
    func upgrade(_ post:PersonalPost){
        guard visible,post.clip != nil,let web=embedded,!web.ready,current==nil,MovieLinks.url(post.code) != nil else{return}
        web.stop();embedded=nil;fallback=false
        revision+=1
    }
    @Published var revision=0
    func run(_ post:PersonalPost,silent:Bool,immersive:Bool) async {
        visible=true;muted=silent
        if av != nil && painted {update(silent);return}
        if embedded != nil {upgrade(post);return}
        started=ProcessInfo.processInfo.systemUptime
        if !immersive {
            // Do not instantiate a web process or stream every cell during a fling.
            try? await Task.sleep(nanoseconds:75_000_000)
        }
        guard !Task.isCancelled,visible else{return}
        if av==nil {
            if post.clip != nil,MovieLinks.url(post.code)==nil,MovieLinks.pending,!fallback {
                for _ in 0..<7 {
                    if !MovieLinks.pending {break}
                    try? await Task.sleep(nanoseconds:40_000_000)
                    guard !Task.isCancelled,visible else{return}
                }
            }
            guard post.clip != nil,let url=MovieLinks.url(post.code),!fallback else{
                fallback=false;useWeb(post);return
            }
            #if DEBUG
            print("QG starting native reel")
            #endif
            current=url
            let player=MovieLinks.take(post.code,url:url)
            guard let item=player.currentItem else{useWeb(post);return}
            av=player
            end=NotificationCenter.default.publisher(for:.AVPlayerItemDidPlayToEndTime,object:item)
                .receive(on:DispatchQueue.main).sink{[weak self] _ in
                    guard let self else{return}
                    self.av?.seek(to:.zero)
                    self.update(self.muted)
                }
            error=NotificationCenter.default.publisher(for:.AVPlayerItemFailedToPlayToEndTime,object:item)
                .receive(on:DispatchQueue.main).sink{[weak self] _ in self?.useWeb(post)}
            status=item.observe(\.status,options:[.initial,.new]){[weak self] item,_ in
                if item.status == .failed {Task{@MainActor in if self?.av?.currentItem === item {self?.useWeb(post)}}}
            }
        }
        update(muted)
        try? await Task.sleep(nanoseconds:3_500_000_000)
        if !Task.isCancelled,visible,!painted,av != nil {useWeb(post)}
    }
}

// The fallback has its own observation lifetime, so creating a native player
// never allocates an extra WKWebView.
private struct EmbeddedMovie:View {
    let post:PersonalPost
    let open:()->Void
    let visible:Bool
    @Binding var muted:Bool
    let immersive:Bool
    @ObservedObject var player:InlineClipPlayer
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body:some View {
        ZStack {
            WebSurface(web:player.web).opacity(player.ready ? 1:0.001).animation(reduce ? nil:.easeOut(duration:0.16),value:player.ready).allowsHitTesting(false).accessibilityHidden(true)
            Button{
                if player.ready {player.paused.toggle();player.update(muted:muted)}
                else {open()}
            }label:{
                ZStack {
                    Color.clear
                    if player.paused || player.failed {
                        Image(systemName:"play.fill").font(.title).foregroundStyle(.white).padding(16).background(.black.opacity(0.38),in:Circle())
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(player.ready && !player.paused ? "Pause":"Play")
            if !immersive { VStack {
                Spacer()
                HStack {
                    Button(action:open){Image(systemName:"arrow.up.left.and.arrow.down.right").font(.system(size:12,weight:.medium)).frame(width:27,height:27).background(.black.opacity(0.38),in:Circle()).frame(width:44,height:44)}.accessibilityLabel("Open reel")
                    Spacer()
                    if player.ready {
                        Button{
                            UISelectionFeedbackGenerator().selectionChanged()
                            muted.toggle();player.update(muted:muted)
                        }label:{
                            Image(systemName:muted ? "speaker.slash.fill":"speaker.wave.2.fill").font(.system(size:12,weight:.medium)).frame(width:27,height:27).background(.black.opacity(0.38),in:Circle()).frame(width:44,height:44)
                        }.accessibilityLabel(muted ? "Unmute":"Mute")
                    }
                }
            }.font(.system(size:15,weight:.medium)).foregroundStyle(.white).padding(5)
            }
        }.task(id:visible){
            guard visible else{
                player.web.setAllMediaPlaybackSuspended(true) {
                    #if DEBUG
                    print("QuietGram feed player suspended")
                    #endif
                }
                return
            }
            player.web.setAllMediaPlaybackSuspended(false,completionHandler:nil)
            if !player.ready && !player.failed {await player.start(post)}
            if !Task.isCancelled && visible {player.update(muted:muted)}
        }.onChange(of:muted){if visible {player.update(muted:$0)}}.onDisappear{player.stop()}
    }
}
struct FeedMovie:View {
    let post:PersonalPost
    let open:()->Void
    let visible:Bool
    @Binding var muted:Bool
    var immersive=false
    @StateObject private var session=MovieSession()
    var body:some View {
        ZStack {
            if let web=session.embedded {
                EmbeddedMovie(post:post,open:open,visible:visible,muted:$muted,immersive:immersive,player:web)
            } else {
                if let player=session.av {
                    MovieLayer(player:player,painted:{session.paint()}).opacity(session.painted ? 1:0.001).allowsHitTesting(false)
                }
                Button{
                    if session.painted {session.paused.toggle();session.update(muted)}
                    else {open()}
                }label:{
                    ZStack {
                        Color.clear
                        if session.paused {Image(systemName:"play.fill").font(.title).padding(16).background(.black.opacity(0.38),in:Circle())}
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(session.painted && !session.paused ? "Pause":"Play")
                if !immersive {
                    VStack {
                        Spacer()
                        HStack {
                            Button(action:open){Image(systemName:"arrow.up.left.and.arrow.down.right").font(.system(size:12,weight:.medium)).frame(width:27,height:27).background(.black.opacity(0.38),in:Circle()).frame(width:44,height:44)}.accessibilityLabel("Open reel")
                            Spacer()
                            Button{muted.toggle()}label:{
                                Image(systemName:muted ? "speaker.slash.fill":"speaker.wave.2.fill").frame(width:27,height:27).background(.black.opacity(0.38),in:Circle()).frame(width:44,height:44)
                            }.accessibilityLabel(muted ? "Unmute":"Mute")
                        }
                    }.padding(5)
                }
            }
        }.foregroundStyle(.white).onReceive(MovieLinks.updated){session.upgrade(post)}
        .task(id:visible ? session.revision : -1){
            if visible {await session.run(post,silent:muted,immersive:immersive)}
            else {session.hide()}
        }.onChange(of:muted){session.update($0)}.onDisappear{session.stop()}
    }
}

private struct PersonalHome:View {
    let browser:Browser
    let visible:Bool
    let profile:()->Void
    let profilePage:(String,Bool)->Browser?
    @State private var posts:[PersonalPost]=[]
    @State private var busy=true
    @State private var createAfterStory=false
    @State private var ownStory:ProfileStory?
    @State private var hasActiveStory=false
    @State private var webSeen=false
    @ObservedObject private var readState=StoryReadState.shared
    @State private var lastRead=Date.distantPast
    @State private var counts=[String:ReelDelivery.Engagement]()
    @State private var lastCounts=Date.distantPast
    @MainActor private func updateCounts()async{
        guard visible,phase == .active,username==Route.creator,ownStory==nil,!posts.isEmpty,
              Date().timeIntervalSince(lastCounts)>100,!MetaIdentity.needsRenewal,let user=MetaIdentity.read() else{return}
        let allowed=Set(posts.map(\.code))
        let api=ReelDelivery(user)
        defer{api.session.finishTasksAndInvalidate()}
        guard let result=try? await api.feedCounts(allowed:allowed),!Task.isCancelled,username==Route.creator,
              MetaIdentity.read()?.token==user.token else{return}
        counts=result;lastCounts=Date()
    }
    @State private var openingStory=false
    @State private var retryStory=false
    @State private var username=""
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var expanded=Set<String>()
    @State private var active:String?
    @State private var muted=true
    @Environment(\.scenePhase) private var phase
    private static let scan = #"""
    if(location.origin!=='https://www.instagram.com'||location.pathname.toLowerCase().replace(/\/$/,'')!=='/'+owner)return [];
    const out=[];
    for(const a of document.querySelectorAll('main a[href],[role="main"] a[href]')){
      if(a.origin!==location.origin||a.closest('aside,nav,header,[role="dialog"],[data-quiet-dock]'))continue;
      const parts=a.pathname.split('/').filter(Boolean),img=a.querySelector('img');
      if(!img || parts.length!==3 || parts[0].toLowerCase()!==owner || !['p','reel'].includes(parts[1]))continue;
      out.push([a.pathname,img.currentSrc||img.src||'']);
      if(out.length===30)break;
    }
    return out;
    """#
    @MainActor private func read(refresh:Bool=false) async {
        lastRead=Date();busy=true;defer{if !Task.isCancelled {busy=false}}
        var path:String?
        for attempt in 0..<10 {
            path=try? await browser.web.evaluateJavaScript("window.quietTarget?.('profile')?.[1]") as? String
            if path != nil || Task.isCancelled {break}
            try? await Task.sleep(nanoseconds:attempt==0 ? 15_000_000:150_000_000)
        }
        guard !Task.isCancelled,let path,let url=DockItem.profile.destination(path),PersonalSurface(browser.web.url) == .home else{return}
        let name=url.lastPathComponent.lowercased()
        if username != name {posts=[];counts=[:];lastCounts = .distantPast;active=nil;expanded.removeAll();hasActiveStory=false;webSeen=false}
        username=name
        if visible && name==Route.creator {
            Task{@MainActor in await browser.checkMeta(for:name)}
            Task{@MainActor in await ProfileSummary.synchronize()}
        }
        if !refresh,let saved=browser.savedFeed,saved.name==name,!saved.items.isEmpty {
            posts=saved.items;active=posts.first?.code
            if Date().timeIntervalSince(saved.date)<45 {return}
        }
        var known=[CreatorClip]()
        if name==Route.creator {known=await CreatorCache.read()?.items ?? []}
        guard !Task.isCancelled,PersonalSurface(browser.web.url) == .home else{return}
        let byCode=Dictionary(uniqueKeysWithValues:known.map{($0.code,$0)})
        let cache=known.filter{$0.inHome && $0.cover != nil}.sorted{$0.date>$1.date}.map{PersonalPost(code:$0.code,image:nil,clip:$0,caption:$0.caption)}
        if posts.isEmpty,let first=cache.first {
            posts=cache;active=first.code
            #if DEBUG
            print("QG feed first link",MovieLinks.url(first.code) != nil)
            #endif
        }
        // Give local rows the first frame. Never block them on profile creation.
        await Task.yield()
        guard !Task.isCancelled,let page=profilePage(path,refresh) else{return}
        var pinned=refresh ? nil:posts.first?.code
        var applied=[String]()
        for attempt in 0..<15 {
            try? await Task.sleep(nanoseconds:attempt<3 ? 130_000_000:450_000_000)
            guard !Task.isCancelled,PersonalSurface(browser.web.url) == .home else{return}
            if page.signingIn || page.failure != nil || (page.web.url != nil && page.web.url?.path != url.path){break}
            if [0,2,5,10].contains(attempt),
               let status=try? await page.web.callAsyncJavaScript(ProfileStory.inspect,arguments:["owner":name],in:nil,contentWorld:.defaultClient) as? String,
               !Task.isCancelled, username==name, status=="active" || status=="plain" || status=="seen" {
                hasActiveStory=status != "plain";webSeen=status=="seen"
            }
            guard let rows=try? await page.web.callAsyncJavaScript(Self.scan,arguments:["owner":name],in:nil,contentWorld:.defaultClient) as? [[String]],!rows.isEmpty,!Task.isCancelled else{continue}
            var live=[PersonalPost]()
            for item in rows where item.count==2 {
                guard let post=PersonalSurface.post(item[0],owner:name) else{continue}
                let code=post.lastPathComponent,clip=byCode[code]
                guard PersonalSurface.isVideo(post,known:clip),!live.contains(where:{$0.code==code}) else{continue}
                live.append(PersonalPost(code:code,image:PersonalSurface.media(item[1]),clip:clip,caption:clip?.caption ?? ""))
            }
            if !live.isEmpty {
                let codes=live.map(\.code)
                if applied != codes {
                    let records=Dictionary((live+cache).map{($0.code,$0)},uniquingKeysWith:{a,_ in a})
                    let order=CreatorIndex.order(publicCodes:codes,saved:cache.map(\.code),first:pinned)
                    if pinned==nil {pinned=order.first}
                    if posts.isEmpty || active==nil || !order.contains(active ?? "") {active=order.first}
                    posts=order.compactMap{records[$0]}
                    browser.savedFeed=(name,posts,Date())
                    applied=codes
                }
            }
            if live.count>=6 && attempt>=2 && !page.firstLoad {break}
        }
        if posts.isEmpty && !Task.isCancelled {posts=cache}
        #if DEBUG
        print("QuietGram personal feed",posts.count,"live",posts.filter{$0.image != nil}.count)
        #endif
    }
    @MainActor private func viewMine() {
        guard !openingStory, visible else{return}
        openingStory=true
        Task { @MainActor in
            defer{openingStory=false}
            for attempt in 0..<4 {
                if attempt>0 {try? await Task.sleep(nanoseconds:150_000_000)}
                guard !Task.isCancelled,visible,!browser.signingIn,browser.surface == .home,
                      !browser.studioOpen,browser.dock != nil else{return}
                if let path=try? await browser.web.evaluateJavaScript("window.quietTarget?.('profile')?.[1]") as? String,
                   let target=ProfileStory.homeTarget(path:path,displayed:username) {
                    ownStory=target
                    return
                }
            }
            retryStory=true
        }
    }
    // Render independently of Instagram's virtualized tray and the post cache.
    private var storyRow:some View {
        ZStack(alignment:.topLeading) {
            Button(action:viewMine) {
                VStack(spacing:5) {
                    ZStack {
                        if let data=browser.dock?.thumbnail,let photo=CoverPool.image(data) {
                            Image(uiImage:photo).resizable().scaledToFill()
                                .frame(width:79,height:79).clipShape(Circle())
                        } else {
                            Image(systemName:"person.crop.circle.fill").resizable()
                                .frame(width:79,height:79).foregroundStyle(.secondary)
                        }
                        let activeStory=hasActiveStory || readState.active.contains(username)
                        let watched=readState.active.contains(username) ? readState.seen.contains(username):webSeen
                        if activeStory && !watched {
                            Circle().stroke(LinearGradient(colors:[.purple,.pink,.orange,.yellow],
                                startPoint:.topTrailing,endPoint:.bottomLeading),lineWidth:3)
                        }
                        if !activeStory || watched {Circle().stroke(Color(uiColor:.systemGray4),lineWidth:1.8)}
                    }.frame(width:87,height:87)
                    Text("Your story").font(.system(size:12)).lineLimit(1)
                }.frame(width:98).contentShape(Rectangle())
            }.accessibilityLabel("View your story").accessibilityIdentifier("home.story.view")
            Button{browser.galleryFirst=true;browser.studioOpen=true}label:{
                Image(systemName:"plus").font(.system(size:15,weight:.bold))
                    .foregroundStyle(Color(uiColor:.systemBackground))
                    .frame(width:25,height:25).background(Color.primary,in:Circle())
                    .overlay(Circle().stroke(Color(uiColor:.systemBackground),lineWidth:2))
                    .frame(width:44,height:44).contentShape(Rectangle())
            }.offset(x:56,y:49).accessibilityLabel("Add to your story").accessibilityIdentifier("home.story.add")
        }.buttonStyle(TouchStyle(compact:true)).foregroundStyle(.primary)
            .padding(.leading,6).frame(width:110,height:FeedChrome.storyHeight,alignment:.leading)
            .background(Color(uiColor:.systemBackground))
    }
    private func postRow(_ post:PersonalPost,width:CGFloat,viewport:CGFloat)->some View {
        let height=FeedChrome.videoHeight(width:width,viewport:viewport)
        let open={browser.load(post.url)}
        return VStack(alignment:.leading,spacing:0){
            ZStack{
                Color.black
                if let cover=post.clip?.cover,let photo=CoverPool.image(cover) {
                    Image(uiImage:photo).resizable().scaledToFill().frame(width:width,height:height).clipped()
                }
                if post.clip?.cover==nil,let image=post.image {
                    AsyncImage(url:image){img in img.resizable().scaledToFill().frame(width:width,height:height).clipped()}placeholder:{Color.clear}
                }
                if active==post.id && ownStory==nil && phase == .active && !browser.showInsights && browser.detail==nil && !browser.composeReel && !browser.studioOpen && !browser.metaSetup && browser.activityInbox==nil && !browser.showTrials && browser.storyRequest==nil {
                    FeedMovie(post:post,open:open,visible:visible,muted:$muted).id(post.id)
                } else {
                    Button(action:open){Color.clear.contentShape(Rectangle())}.accessibilityLabel("Open reel")
                }
                LinearGradient(colors:[.black.opacity(0.42),.clear],startPoint:.top,endPoint:.bottom)
                    .frame(height:94).frame(maxHeight:.infinity,alignment:.top).allowsHitTesting(false)
                HStack(spacing:8){
                    Button(action:profile){
                        HStack(spacing:8){
                            if let data=browser.dock?.thumbnail,let photo=CoverPool.image(data) {
                                Image(uiImage:photo).resizable().scaledToFill().frame(width:33,height:33).clipShape(Circle())
                            } else {Image(systemName:"person.circle.fill").resizable().frame(width:33,height:33).foregroundStyle(.secondary)}
                            Text(username).font(.system(size:14,weight:.semibold))
                        }
                    }
                    Spacer()
                    Menu{
                        Button("Open reel",action:open)
                        Button("View insights"){browser.detail=ReelRef(post.code)}
                        Button("Copy link"){UIPasteboard.general.url=post.url}
                        if username==Route.creator {Button("Create reel"){browser.composeReel=true}}
                    }label:{Image(systemName:"ellipsis").frame(width:38,height:40)}
                }.padding(.leading,11).padding(.trailing,6).frame(height:55).foregroundStyle(.white).shadow(color:.black.opacity(0.44),radius:2,y:1)
                    .frame(maxHeight:.infinity,alignment:.top)
            }.frame(width:width,height:height).clipped()
                .background(GeometryReader{g in Color.clear.preference(key:VideoPositions.self,value:[post.id:g.frame(in:.named("feed")).midY])})
            HStack(spacing:13){
                Button(action:open){
                    HStack(spacing:6){Image(systemName:"heart");if let n=counts[post.code]?.likes ?? post.clip?.likes {Text(n.formatted()).font(.system(size:14,weight:.semibold))}}
                }.accessibilityLabel("Open reel to view likes")
                Button(action:open){
                    HStack(spacing:6){Image(systemName:"bubble.right").scaleEffect(x:-1,y:1);if let n=counts[post.code]?.comments ?? post.clip?.comments {Text(n.formatted()).font(.system(size:14,weight:.semibold))}}
                }.accessibilityLabel("Open reel to view comments")
                ShareLink(item:post.url){TabMark(item:.inbox).stroke(style:StrokeStyle(lineWidth:2,lineCap:.round,lineJoin:.round)).frame(width:24,height:24)}
                Spacer()
                Button{browser.detail=ReelRef(post.code)}label:{
                    Image(systemName:"chart.bar").font(.system(size:21,weight:.medium))
                        .frame(width:44,height:44).contentShape(Rectangle())
                }.accessibilityLabel("View insights")
            }.font(.system(size:21,weight:.regular)).frame(height:46).padding(.leading,12).padding(.trailing,2)
            VStack(alignment:.leading,spacing:5) {
                if !post.caption.isEmpty {
                    let full=expanded.contains(post.id)
                    HStack(alignment:.firstTextBaseline,spacing:8){
                        Button(action:profile){Text(username).fontWeight(.semibold).lineLimit(1)}.layoutPriority(1)
                        Button {
                            withAnimation(reduce ? nil:.easeInOut(duration:0.18)){
                                if full {expanded.remove(post.id)} else {expanded.insert(post.id)}
                            }
                        } label: {
                            Text(post.caption).lineSpacing(2).lineLimit(full ? nil:1)
                                .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                                .frame(maxWidth:.infinity,alignment:.leading)
                        }.accessibilityHint(full ? "Collapse caption":"Expand caption")
                    }.font(.system(size:14))
                }
                if let date=post.clip?.date {
                    Text(date.timeIntervalSinceNow > -604800 ? date.formatted(.relative(presentation:.numeric)):date.formatted(.dateTime.day().month(.abbreviated)))
                        .font(.system(size:12)).foregroundStyle(.secondary)
                }
            }.padding(.horizontal,12).padding(.bottom,20)
        }.frame(width:width).buttonStyle(TouchStyle()).tint(.primary)
    }
    var body:some View {
        GeometryReader { geo in
            let top=geo.safeAreaInsets.top
            let bottom=geo.safeAreaInsets.bottom
            let viewport=geo.size.height+top+bottom
            let width=geo.size.width
            ScrollViewReader { scroll in
                ScrollView(.vertical,showsIndicators:false) {
                    // This header must stay mounted while the rows are recycled.
                    VStack(spacing:0){
                        // Keep the real activity popover in the same clipping
                        // region as the heart. Only the avatar owns the left strip.
                        ZStack(alignment:.topLeading) {
                            PageViewport(web:browser.web,headerViewport:geo.size.height,scrollEnabled:false)
                                .frame(width:width,height:FeedChrome.headerHeight)
                            storyRow.padding(.top,FeedChrome.controlsHeight)
                        }
                            .padding(.top,top)
                            .id("feed-top")
                            .background(GeometryReader{header in
                                Color.clear.preference(key:FeedOffset.self,value:max(0,-header.frame(in:.named("feed")).minY))
                            })
                        LazyVStack(spacing:0) {
                            ForEach(posts){post in postRow(post,width:width,viewport:viewport)}
                            if posts.isEmpty {
                                if busy {LoadingLayout(kind:.feedRow)}
                                else {Button("View profile",action:profile).padding(18)}
                            }
                        }
                        Color.clear.frame(height:bottom+68)
                    }
                }
                .coordinateSpace(name:"feed")
                .frame(width:width,height:viewport)
                .background(Color(uiColor:.systemBackground))
                .overlay(alignment:.top){
                    if top>0 {
                        Rectangle().fill(.ultraThinMaterial)
                            .frame(height:top+12)
                            .mask(LinearGradient(stops:[.init(color:.black,location:0),
                                .init(color:.black.opacity(0.87),location:0.48),
                                .init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom))
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .offset(y:-top)
                .onPreferenceChange(VideoPositions.self){positions in
                    let center=top+(geo.size.height-50)/2
                    let nearest=positions.min{abs($0.value-center)<abs($1.value-center)}
                    let id=nearest.flatMap{abs($0.value-center)<width*0.95 ? $0.key:nil}
                    if active != id {active=id}
                }
                .onReceive(browser.reselect){ key in
                    guard visible,key == .home else{return}
                    withAnimation(reduce ? nil:.easeOut(duration:0.24)){scroll.scrollTo("feed-top",anchor:.top)}
                }
                .refreshable{if !busy {await read(refresh:true);lastCounts = .distantPast;await updateCounts()}}
            }
        }.environment(\.layoutDirection,.leftToRight).task{await read()}
            .task(id:visible && phase == .active && !busy && username==Route.creator && !posts.isEmpty){
                if visible && !busy{await updateCounts()}
            }
            .modifier(ForegroundRefresh(interval:150,enabled:visible && ownStory==nil && !busy && !browser.studioOpen && !browser.composeReel && browser.activityInbox==nil){
                guard !username.isEmpty,Date().timeIntervalSince(lastRead)>90 else{return}
                Task{@MainActor in await read(refresh:true)}
            })
            .modifier(ForegroundRefresh(interval:300,enabled:visible && username==Route.creator && ownStory==nil && !browser.studioOpen){
                Task{@MainActor in await ProfileSummary.synchronize()}
            })
            .task(id:visible && phase == .active && ownStory==nil && !browser.studioOpen && username==Route.creator){
                guard visible,phase == .active,ownStory==nil,!browser.studioOpen,username==Route.creator else{return}
                while !Task.isCancelled{
                    do{try await Task.sleep(nanoseconds:1_000_000_000)}catch{return}
                    if let user=MetaIdentity.read(),!MetaIdentity.needsRenewal {
                        let api=ReelDelivery(user)
                        defer{api.session.finishTasksAndInvalidate()}
                        if let frames=try? await api.currentStories(),!Task.isCancelled,username==Route.creator {
                            readState.update(username,frames)
                        }
                    }
                    do{try await Task.sleep(nanoseconds:179_000_000_000)}catch{return}
                }
            }
            .fullScreenCover(item:$ownStory,onDismiss:{
                if createAfterStory {createAfterStory=false;browser.galleryFirst=true;browser.studioOpen=true}
            }){item in HomeStoryScreen(story:item,portrait:browser.dock?.thumbnail){createAfterStory=true}}
            .alert("Couldn’t verify your profile",isPresented:$retryStory){
                Button("Try again"){viewMine()}
                Button("Cancel",role:.cancel){}
            }
    }
}
