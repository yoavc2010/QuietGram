import UniformTypeIdentifiers
import SwiftUI
import WebKit
import Charts
import Combine

struct ExportedStory: Identifiable {
    let id = UUID()
    let url:URL
}

private final class ProfessionalPage: NSObject,ObservableObject,WKNavigationDelegate,WKUIDelegate {
    let web:WKWebView
    let upload:URL?
    @Published var loading=true
    @Published var problem:String?
    @Published var host=""
    @Published var askFile=false
    private var pending: (@MainActor ([URL]?)->Void)?
    private var watch:NSKeyValueObservation?
    private var start:URL
    init(upload:URL?,initial:URL?=nil) {
        self.upload=upload
        start=initial ?? (upload==nil ? ProfessionalRoute.insights(30) : ProfessionalRoute.suite)
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        config.allowsInlineMediaPlayback=true
        // Avoid changing the site login form or copying session data.
        let protection = """
        (() => {
          if (!['www.instagram.com','instagram.com','business.facebook.com'].includes(location.hostname))return;
          const style=document.createElement('style');
          style.textContent='a[href="/reels/"],a[href="/reels"],a[href="/watch/"]{display:none!important}';
          document.documentElement.appendChild(style);
        })();
        """
        config.userContentController.addUserScript(WKUserScript(source:protection,injectionTime:.atDocumentEnd,forMainFrameOnly:true))
        web=WKWebView(frame:.zero,configuration:config)
        super.init()
        web.navigationDelegate=self;web.uiDelegate=self
        web.allowsLinkPreview=false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        watch=web.observe(\.url,options:[.new]){[weak self] view,_ in
            guard let self,let url=view.url,url.scheme=="https" else{return}
            self.host=url.host ?? ""
            if !ProfessionalRoute.allows(url) {
                view.stopLoading()
                self.problem="הקישור יוצא מאזור הניהול. אפשר לחזור למסך הקודם."
            }
        }
        open(start)
    }
    func open(_ url:URL){
        guard ProfessionalRoute.allows(url) else{return}
        start=url;problem=nil;loading=true
        web.load(URLRequest(url:url,cachePolicy:upload==nil ? .reloadIgnoringLocalCacheData:.useProtocolCachePolicy))
    }
    func reload(){open(start)}
    func back(){
        problem=nil
        if let entry=web.backForwardList.backList.reversed().first(where:{ProfessionalRoute.allows($0.url)}) {
            web.go(to:entry)
        } else { reload() }
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void){
        guard let url=action.request.url else{decisionHandler(.cancel);return}
        if action.targetFrame?.isMainFrame==false {
            decisionHandler(["https","blob","about","data"].contains(url.scheme ?? "") ? .allow:.cancel);return
        }
        guard ProfessionalRoute.allows(url) else {
            decisionHandler(.cancel);loading=false
            if url.scheme=="https" || action.navigationType == .linkActivated {
                problem="הקישור אינו חלק ממסך הניהול הנתמך. נשארת בתוך QuietGram."
            }
            return
        }
        if action.targetFrame==nil {decisionHandler(.cancel);webView.load(action.request)}
        else {decisionHandler(.allow)}
    }
    func webView(_ webView:WKWebView,decidePolicyFor response:WKNavigationResponse,decisionHandler:@escaping (WKNavigationResponsePolicy)->Void){
        let valid = !response.isForMainFrame || response.response.url.map(ProfessionalRoute.allows)==true
        decisionHandler(valid ? .allow:.cancel)
        if !valid {loading=false;problem="ההפניה מחוץ לממשק הניהול נחסמה."}
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){
        loading=false
        #if DEBUG
        if webView.url?.path.hasPrefix("/accounts/insights")==true {print("QuietGram opened insights page")}
        #endif
    }
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){ fail(error) }
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error){fail(error)}
    private func fail(_ error:Error){
        let e=error as NSError
        if e.code==NSURLErrorCancelled || (e.domain=="WebKitErrorDomain" && e.code==102){return}
        loading=false;problem="לא ניתן לטעון את מסך הניהול בתוך האפליקציה."
    }
    @available(iOS 18.4,*)
    func webView(_ webView:WKWebView,runOpenPanelWith parameters:WKOpenPanelParameters,initiatedByFrame frame:WKFrameInfo,completionHandler:@escaping @MainActor ([URL]?)->Void) {
        guard upload != nil, pending==nil, frame.isMainFrame,frame.securityOrigin.protocol=="https",
              frame.securityOrigin.host=="business.facebook.com",ProfessionalRoute.business(webView.url),
              !parameters.allowsDirectories else{completionHandler(nil);return}
        pending=completionHandler
        askFile=true
    }
    @MainActor func resolve(_ confirmed:Bool){
        let callback=pending;pending=nil
        if confirmed,let upload,ProfessionalRoute.business(web.url) {callback?([upload])}
        else {callback?(nil)}
    }
}

struct ProfessionalView:View {
    @StateObject private var page:ProfessionalPage
    @Environment(\.dismiss) private var dismiss
    let link:URL?
    @State private var message=""
    @State private var guidance=true
    let reel:Bool
    let post:Bool
    init(upload:URL,link:URL?=nil,reel:Bool=false,post:Bool=false){
        self.post=post
        self.reel=reel
        self.link=link
        _page=StateObject(wrappedValue:ProfessionalPage(upload:upload))
    }
    @MainActor private func fill(_ url:URL) async {
        guard ProfessionalRoute.business(page.web.url) else{message="פתח את עורך הסטורי ב־Meta.";return}
        let script = #"""
        if(location.origin!=='https://business.facebook.com'||!/^\/(latest|business)\//.test(location.pathname))return false;
        const el=document.activeElement;
        if(!(el instanceof HTMLInputElement)||el.disabled||el.readOnly||el.value.trim()||!el.getClientRects().length)return false;
        const label=[el.placeholder,el.getAttribute('aria-label'),...(Array.from(el.labels||[]).map(x=>x.innerText))].join(' ');
        if(!['text','url'].includes(el.type)||(el.type!=='url'&&!/\b(url|link|website)\b|קישור|כתובת אתר|https:\/\//i.test(label)))return false;
        Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(el,targetURL);
        el.dispatchEvent(new Event('input',{bubbles:true}));
        el.dispatchEvent(new Event('change',{bubbles:true}));
        return el.value===targetURL;
        """#
        let succeeded=try? await page.web.callAsyncJavaScript(script,arguments:["targetURL":url.absoluteString],in:nil,contentWorld:.defaultClient) as? Bool
        message=succeeded==true ? "הכתובת מולאה. אשר את המדבקה ובדוק אותה לפני הפרסום.":"בחר שדה קישור ריק או העתק והדבק בו ידנית."
    }
    private func linkBar(_ url:URL)->some View {
        VStack(alignment:.leading,spacing:6){
            HStack{
                Label(url.host ?? "קישור",systemImage:"link").lineLimit(1)
                Spacer()
                Button("העתקה"){
                    UIPasteboard.general.setItems([["public.utf8-plain-text":url.absoluteString]],options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(300)])
                    message="הקישור הועתק לחמש דקות. הדבק אותו במדבקת הקישור."
                }
                Button("מילוי בשדה"){Task{await fill(url)}}
            }.buttonStyle(.bordered)
            Text(message.isEmpty ? "אם מופיעה מדבקת קישור, בחר בה והקש בשדה הכתובת. ללא מדבקה הקישור לא יופיע בסטורי.":message).font(.caption)
        }.font(.footnote).padding(.horizontal,12).padding(.vertical,6)
    }
    var body:some View {
        VStack(spacing:0){
            HStack {
                Button {dismiss()} label:{ Image(systemName:"xmark").frame(width:42,height:44) }.accessibilityLabel("סגירה")
                Spacer()
                VStack(spacing:2){
                    Text(post ? "יצירת פוסט ב־Meta":reel ? "יצירת ריל ב־Meta":"יצירת סטורי ב־Meta").font(.headline)
                    Text(page.host).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Button {page.back()} label:{Image(systemName:"chevron.backward").frame(width:36,height:44)}.accessibilityLabel("חזרה")
                Button {page.reload()} label:{Image(systemName:"arrow.clockwise").frame(width:36,height:44)}.accessibilityLabel("טעינה מחדש")
            }.foregroundStyle(.primary).padding(.horizontal,5)
            if let link {linkBar(link)}
            if guidance {
                HStack {
                    Text(post ? "בחר יצירת פוסט ואת חשבון האינסטגרם שלך. לצירוף המדיה בחר בהוספת תמונה או סרטון. בדוק את התצוגה לפני פרסום.":reel ? "בחר יצירת ריל ואת חשבון האינסטגרם שלך. לחץ על הוספת סרטון כדי לצרף את הקובץ.":"בחר ״יצירת סטורי״ ואז ״הוספת תמונה או סרטון״. אשר את הקובץ הערוך ובדוק שבחרת את חשבון האינסטגרם הנכון לפני הפרסום.")
                        .font(.footnote).fixedSize(horizontal:false,vertical:true)
                    Button("הבנתי"){guidance=false}.font(.footnote.bold())
                }.padding(12).background(.thinMaterial)
            }
            Divider()
            if let problem=page.problem {
                VStack(spacing:16){
                    Text(problem).multilineTextAlignment(.center)
                    Button("טעינה מחדש"){page.reload()}.buttonStyle(.borderedProminent)
                    Button("חזרה"){page.back()}
                }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                WebSurface(web:page.web).overlay(alignment:.top){if page.loading {ProgressView().padding(14).background(.regularMaterial,in:Capsule()).padding(12)}}
            }
        }.environment(\.layoutDirection,.rightToLeft)
        .alert("להעביר את הקובץ ל־Meta?",isPresented:$page.askFile){
            Button("בחירת הקובץ הערוך"){page.resolve(true)}
            Button("ביטול",role:.cancel){page.resolve(false)}
        } message:{Text("הקובץ יועבר לטופס שפתחת ב־business.facebook.com. הפרסום דורש פעולה נפרדת שלך.")}
        .onDisappear{page.resolve(false);page.web.stopLoading()}
    }
}

struct QuietInsightsView:View {
    let source:WKWebView
    @State private var history:[DashboardSample]=[]
    @State private var library:CreatorIndex?
    @State private var trendKey="views"
    @State private var audienceKey="total"
    @State private var contentScope="all"
    @State private var contentKind="all"
    @State private var chartHelp=false
    @State private var displayTools=false
    @Namespace private var underline
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var report:DailyReport?
    @State private var daily:[DashboardSample]=[]
    @State private var connect=false
    @State private var hasMeta=false
    @State private var suiteLogin=false
    @State private var syncing=false
    @State private var failedSync=false
    @State private var syncIssue:String?
    @State private var syncPage:ProfessionalPage?
    @Environment(\.scenePhase) private var phase
    @State private var syncTicket:Int?
    @State private var lastAttempt=Date()
    @State private var apiReference:Date?
    private var reference:Date {apiReference ?? lastAttempt}
    @State private var lastWebRead:Date?
    @State private var metaRead:Date?
    @State private var period:[String:String]=[:]
    @State private var instagram:[String:String]=[:]
    private func series(_ key:String)->TrendWindow {
        if key=="total" {return TrendWindow(metric:key,days:days,daily:history)}
        return TrendWindow(metric:key,days:days,daily:daily,now:DailyReport.local(DailyReport.end(reference)))
    }
    @State private var totals:[String:String]=[:]
    @State private var changes:[String:Double]=[:]
    @State private var values:[String:String]=[:]
    private func mergeValues(){
        var output=DailyReport.resolve(saved:[:],sums:totals,
            web:instagram,verified:verified,period:period)
        if let n=DashboardSeries.readings(output)["net"], n>0 {output["net"]="+"+n.formatted()}
        values=output
    }
    @ViewBuilder private func comparison(_ key:String)->some View {
        if let change=changes[key],values[key]==totals[key],
           let prior=Calendar.current.date(byAdding:.day,value:-days,to:DailyReport.local(DailyReport.end(reference))){
            let rate=String(format:"%+.1f%%",change)
            Text(rate+" vs. "+prior.formatted(.dateTime.locale(Locale(identifier:"en_US")).month(.abbreviated).day()))
                .font(.system(size:12)).lineLimit(1).minimumScaleFactor(0.76).foregroundStyle(change>0 ? Color.green:muted)
        }
    }
    private func updateReport(_ incoming:DailyReport?) {
        report=incoming
        daily=incoming?.samples(now:reference) ?? []
        var merged=[String:String]()
        for key in ["views","interactions","visits","clicks","follows"] {
            if let n=incoming?.sum(key,days:days,now:reference) {merged[key]=n.formatted()}
        }
        totals=merged
        changes=Dictionary(uniqueKeysWithValues:merged.keys.compactMap { key in
            incoming?.change(key,days:days,now:reference).map{(key,$0)}
        })
        mergeValues()
    }
    @MainActor private func record(_ data:[String:String],owner:String?) {
        guard verified,let owner,let directory=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first else{return}
        history=(try? DashboardSeries.save(owner:owner,period:days,report:data.filter{$0.key=="total"},directory:directory)) ?? []
        var folder=directory.appendingPathComponent("QuietInsights",isDirectory:true)
        var flags=URLResourceValues();flags.isExcludedFromBackup=true
        try? folder.setResourceValues(flags)
    }
    @MainActor private func syncDaily(_ ticket:Int) async {
        guard ticket==generation,DailyReport.end(lastAttempt)==DailyReport.end(),var current=report,!connect,!suiteLogin,
              current.owner==Route.creator,reportOwner==DashboardSeries.owner("/"+Route.creator+"/") else{return}
        let end=DailyReport.end(),requestedDays=days
        func valid()->Bool {
            !Task.isCancelled && ticket==generation && days==requestedDays && !connect && !suiteLogin &&
            report?.asset==current.asset && end==DailyReport.end()
        }
        syncing=true;failedSync=false
        defer{if ticket==generation {syncing=false}}
        let account=MetaIdentity.read()
        hasMeta=account != nil && !MetaIdentity.needsRenewal
        var apiRows=DailyReport.Rows()
        if let account,hasMeta {
            let result:ReelDelivery.Insights?
            do {result=try await ProfileSummary.fetch(current,account:account,days:requestedDays)}
            catch {
                guard valid() else{return}
                result=nil
                syncIssue=(error as? ReelError)?.errorDescription ?? "Instagram unavailable · Retrying automatically"
                failedSync=true
            }
            guard valid(),MetaIdentity.read()?.token==account.token else{return}
            hasMeta = !MetaIdentity.needsRenewal
            if let result,result.end==end {
                apiReference=result.reference
                if DailyReport.end(reference) != end {instagram=[:];verified=false}
                period=result.period
                if let views=period["views"] {
                    metaRead=result.received
                    if requestedDays==30 {ProfileSummary.publish(views,at:result.received,reference:result.reference,account:account.account)}
                } else {syncIssue="Instagram did not return views for these dates."}
                apiRows=result.rows
                if !apiRows.isEmpty {do{try current.commit(apiRows)}catch{failedSync=true}}
                updateReport(current)
                if !values.isEmpty || !daily.isEmpty {waiting=false}
            }
        }
        let last=DailyReport.dateKey(DailyReport.end(reference))
        let core=["views","reach","interactions"]
        let required=["reach","interactions","visits","clicks"]
        func complete(_ keys:[String])->Bool {
            let first=DailyReport.interval(requestedDays,now:reference).start
            let samples=current.samples(now:reference).filter{$0.day>=DailyReport.local(first)}
            return samples.count==requestedDays && samples.allSatisfy{row in keys.allSatisfy{row.counts[$0] != nil}}
        }
        let freshCore=core.allSatisfy{apiRows[last]?[$0] != nil}
        if current.business.isEmpty || (period["views"] != nil && freshCore && complete(required+["follows"])) {
            failedSync=failedSync || !complete(core) || !freshCore
            return
        }
        let worker=ProfessionalPage(upload:nil,initial:current.reportURL(days:requestedDays,now:reference))
        syncPage=worker
        defer{worker.web.stopLoading();if syncPage===worker {syncPage=nil}}
        var collected=DailyReport.Rows()
        var stable=0
        for _ in 0..<24 {
            do{try await Task.sleep(nanoseconds:650_000_000)}catch{return}
            guard valid() else{return}
            if worker.problem != nil {break}
            if worker.web.url?.host != "business.facebook.com" {
                if !worker.web.isLoading,let url=worker.web.url,url.host?.hasSuffix(".facebook.com")==true,
                   url.path.hasPrefix("/login"){break}
                continue
            }
            guard let rows=try? await worker.web.callAsyncJavaScript(DailyReport.script,arguments:["asset":current.asset,"business":current.business],in:nil,contentWorld:.defaultClient) as? DailyReport.Rows,
                  !rows.isEmpty,valid() else{continue}
            // Keep partial tables even if yesterday or a different metric is missing.
            let prior=collected
            for (day,row) in rows {
                var fresh=row.filter{$0.key != "views"}
                if let exact=apiRows[day]{fresh.merge(exact){_,new in new}}
                collected[day,default:[:]].merge(fresh){_,new in new}
            }
            stable = prior==collected ? stable+1:0
            if required.allSatisfy({collected[last]?[$0] != nil}) && stable>=2 {break}
        }
        guard valid() else{return}
        if !collected.isEmpty {
            do{try current.commit(collected)}catch{failedSync=true}
            updateReport(current)
            if !daily.isEmpty {waiting=false}
        }
        failedSync = failedSync || !complete(required) || period["views"]==nil
    }
    private var dailyStatus:some View {
        let window=series("views")
        return HStack {
            VStack(alignment:.leading,spacing:3){
                Text(DailyReport.label(days:days,now:reference)).fontWeight(.semibold)
                if let stamp=metaRead,values["views"] != nil {
                    Text("Instagram API · "+stamp.formatted(date:.omitted,time:.shortened))
                    if DailyReport.end(reference) != DailyReport.end(lastAttempt) {
                        Text("Latest reported day · Newer dates pending")
                    }
                } else if !hasMeta {
                    Text("Connect Instagram for account views.")
                } else if let syncIssue {
                    Text(syncIssue)
                } else {
                    Text(readingSummary || syncing ? "Checking views…" : "Views unavailable · Retrying automatically")
                }
                if let date=window.samples.last?.day,window.samples.count<days {
                    Text("Chart through "+date.formatted(.dateTime.month(.abbreviated).day())+" · Missing days omitted")
                }
            }.foregroundStyle(muted)
            Spacer()
            if syncing {ProgressView().controlSize(.small)}
            else if MetaIdentity.needsRenewal {
                Button("Reconnect Meta"){connect=true}.fontWeight(.semibold)
            }else if !hasMeta {
                Button("Connect Meta"){connect=true}.fontWeight(.semibold)
            }else if failedSync {
                Button("Refresh"){refresh()}.fontWeight(.semibold)
            }
        }.font(.caption)
    }
    @StateObject private var page=ProfessionalPage(upload:nil)
    @Environment(\.dismiss) private var dismiss
    @State private var days=30
    @State private var generation=0
    @State private var waiting=true
    @State private var issue:String?
    @State private var verified=false
    @State private var selection="views"
    @State private var tab=0
    @State private var info=false
    @Environment(\.colorScheme) private var scheme
    private var card:Color {scheme == .dark ? Color(white:0.13):Color(red:0.938,green:0.945,blue:0.955)}
    private var surface:Color {Color(uiColor:.systemBackground)}
    private var muted:Color {scheme == .dark ? Color(white:0.7):Color(red:0.40,green:0.435,blue:0.47)}
    private let pink=Color(red:0.96,green:0,blue:0.79)
    private let tabs=["Home","Performance","Content","Audience"]
    private let rows=[
        ("views","Views"),("viewers","Viewers"),("reach","Accounts reached"),("interactions","Interactions"),("engaged","Accounts engaged"),
        ("activity","Profile activity"),("visits","Profile visits"),("clicks","Link clicks"),("taps","External link taps"),("total","Total followers"),
        ("net","Net followers"),("follows","New followers"),("unfollows","Unfollows"),("likes","Likes"),("comments","Comments"),("shares","Shares"),("saves","Saves")]
    private let parts=[("reels","Reels"),("stories","Stories"),("posts","Posts"),("followers","Followers"),("others","Non-followers")]
    private var available:[String]{["views","interactions"].filter{group in (contentKind=="all" && series(group).drawable) || parts.contains{(contentKind=="all" || contentKind==$0.0) && values[group+"_"+$0.0] != nil}}}
    @State private var reportOwner:String?
    private func refresh(reset:Bool=false){
        let rollover=DailyReport.end(lastAttempt) != DailyReport.end()
        syncTicket=nil;syncing=false;failedSync=false;lastAttempt=Date();lastWebRead=nil
        period=[:];apiReference=nil;metaRead=nil;syncIssue=nil;instagram=[:];verified=false
        mergeValues()
        if reset || rollover || (values.isEmpty && daily.isEmpty) {
            instagram=[:];waiting=true;verified=false;history=[];updateReport(nil);library=nil
        }
        issue=nil
        page.open(ProfessionalRoute.insights(days));generation+=1
    }
    @State private var readingSummary=true
    @MainActor private func read() async {
        readingSummary=true
        let requestedEnd=DailyReport.end(lastAttempt)
        defer{if !Task.isCancelled {readingSummary=false}}
        let profile=try? await source.evaluateJavaScript("window.quietTarget?.('profile')?.[1]") as? String
        guard !Task.isCancelled else{return}
        let owner=profile.flatMap(DashboardSeries.owner)
        if reportOwner != owner || owner==nil {
            instagram=[:];period=[:];history=[];verified=false;waiting=true;updateReport(nil)
        }
        reportOwner=owner
        if let profile,DockItem.profile.destination(profile)?.lastPathComponent.lowercased()==Route.creator {
            library=await CreatorCache.read()
            guard !Task.isCancelled else{return}
            let id=MetaIdentity.read()?.account
            let saved=await Task.detached(priority:.userInitiated){DailyReport.cached(account:id)}.value
            guard !Task.isCancelled else{return}
            hasMeta=id != nil && !MetaIdentity.needsRenewal
            updateReport(saved)
            if saved != nil {syncTicket=generation}
            if !values.isEmpty || !daily.isEmpty {waiting=false}
            #if DEBUG
            print("QuietGram daily history",daily.count,"views",series("views").samples.count)
            #endif
        } else {library=nil;updateReport(nil)}
        #if DEBUG
        print("QuietGram chart profile",owner != nil)
        #endif
        var previous=[String:String]()
        var shape=""
        for _ in 0..<28 {
            try? await Task.sleep(nanoseconds:550_000_000)
            guard !Task.isCancelled else{return}
            if page.problem != nil {break}
            if page.loading || page.web.isLoading {continue}
            guard let result=try? await page.web.evaluateJavaScript(InsightsReader.script) as? [String:Any],
                  !Task.isCancelled,let data=result["data"] as? [String:String] else{continue}
            guard requestedEnd==DailyReport.end() else{return}
            let range=result["range"] as? [String] ?? []
            let exact=DailyReport.matches(range,days:days,now:reference)
            if !exact && DailyReport.end(reference) != requestedEnd {continue}
            if !range.isEmpty && !exact {
                issue="Instagram returned different dates. Checking Meta."
                continue
            }
            let actual=Int(result["days"] as? String ?? "")
            if let actual, actual != days {
                instagram=[:];mergeValues();history=[];waiting=daily.isEmpty
                issue="Instagram returned a \(actual)-day report. Select \(actual) days to view it."
                continue
            }
            #if DEBUG
            if let info=result["shape"] as? String,info != shape {
                shape=info;print("QuietGram dashboard period \(actual ?? 0) metrics \(data.keys.sorted().joined(separator:","))")
            }
            #endif
            guard !data.isEmpty else{continue}
            if !exact && actual==nil && days != 30 {
                issue="This date range could not be verified. Try the default report."
                continue
            }
            if verified && !exact {continue}
            if exact != verified || lastWebRead==nil {instagram=[:]}
            verified=exact
            lastWebRead=Date()
            let accepted=data.filter{$0.key != "views" && (exact || !$0.key.hasPrefix("views_"))}
            instagram.merge(accepted){_,fresh in fresh};mergeValues();issue=nil;waiting=false
            if previous != data {
                record(data,owner:owner)
            }
            if !available.contains(selection){selection=available.first ?? "views"}
            if exact && previous==data && data["interactions"] != nil && (data["visits"] != nil || data["total"] != nil) {return}
            previous=data
        }
        if !Task.isCancelled {waiting=false}
    }
    private var summaryText:String {
        let title=verified || !totals.isEmpty ? "Instagram • \(days) days":"Instagram • Default report"
        return ([title]+rows.compactMap{key,label in values[key].map{label+"  "+$0}}).joined(separator:"\n")
    }
    private var header:some View {
        ZStack {
            Text("Your dashboard").font(.system(size:16,weight:.bold))
                .lineLimit(1).minimumScaleFactor(0.82).padding(.horizontal,92)
            HStack {
                Button{dismiss()} label:{
                    Image(systemName:"chevron.left").font(.system(size:20,weight:.medium))
                        .frame(width:44,height:44).modifier(DockGlass())
                }.accessibilityLabel("Back")
                Spacer()
                HStack(spacing:0){
                    ShareLink(item:summaryText) {
                        Image(systemName:"square.and.arrow.up").frame(width:46,height:44)
                    }.disabled(values.isEmpty).accessibilityLabel("Share summary")
                    Button{info=true} label:{Image(systemName:"info.circle").frame(width:46,height:44)}
                        .accessibilityLabel("About this report")
                }.font(.system(size:21,weight:.medium)).modifier(DockGlass())
            }.buttonStyle(TouchStyle(compact:true))
        }.padding(.horizontal,15).frame(height:50)
    }
    private var tabsRow:some View {
        GeometryReader { geometry in
          HStack(spacing:0){
            ForEach(tabs.indices,id:\.self){i in
                Button{tab=i} label:{
                    Text(tabs[i]).font(.system(size:14,weight:.semibold))
                        .minimumScaleFactor(0.65).lineLimit(1)
                        .foregroundStyle(tab==i ? Color.primary:muted)
                        .padding(.horizontal,4).frame(maxWidth:.infinity).frame(height:46)
                        .contentShape(Rectangle())
                        .overlay(alignment:.bottom){if tab==i {Rectangle().fill(Color.primary).frame(maxWidth:79).frame(height:2).matchedGeometryEffect(id:"tab",in:underline)}}
                }.buttonStyle(.plain).accessibilityAddTraits(tab==i ? .isSelected:[])
                    .frame(width:geometry.size.width * [0.23,0.29,0.23,0.25][i])
            }
          }
        }.animation(reduceMotion ? nil:.easeInOut(duration:0.18),value:tab).frame(height:46).padding(.horizontal,5).overlay(alignment:.bottom){Divider()}
    }
    private var rangeMenu:some View {
        Menu {
            Picker("Time period",selection:$days) {
                ForEach(ProfessionalRoute.periods,id:\.self){d in Text("\(d) days").tag(d)}
            }
            Button(action:{refresh()}){Label("Refresh",systemImage:"arrow.clockwise")}
        } label:{
            HStack(spacing:6) {
                Text("\(days) days")
                Image(systemName:"chevron.down").font(.system(size:13,weight:.semibold))
            }.font(.system(size:14,weight:.semibold)).foregroundStyle(muted).frame(minHeight:42)
        }
    }
    private func mix(_ metric:String,audience:Bool)->[ShareSlice] {
        let labels=parts.filter{["followers","others"].contains($0.0)==audience}
        return labels.enumerated().compactMap {index,part in
            guard let raw=values[metric+"_"+part.0],let fraction=DashboardSeries.fraction(raw) else{return nil}
            return ShareSlice(id:part.0,title:part.1,raw:raw,value:fraction,tint:[pink,Color(red:0.47,green:0.19,blue:0.96),Color(red:0.95,green:0.48,blue:0.11)][index])
        }
    }
    private var viewsCard:some View {
        let window=series("views")
        return Button{
            trendKey="views";selection="views"
            tab=1
        } label:{
            VStack(alignment:.leading,spacing:6){
                Text("Views").font(.system(size:12,weight:.semibold)).foregroundStyle(muted)
                Text(values["views"] ?? "—").font(.system(size:20,weight:.bold)).lineLimit(1).minimumScaleFactor(0.65)
                comparison("views")
                Spacer(minLength:0)
                if window.drawable {
                    TrendPlot(window:window,metric:"views",color:pink,mini:true)
                } else {
                    Text("Waiting for daily data").font(.caption).foregroundStyle(muted)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                .padding(16).background(card,in:RoundedRectangle(cornerRadius:12))
        }.buttonStyle(.plain)
    }
    private func compactCard(_ key:String,_ title:String,destination:Int)->some View {
        Button{
            if destination==3 {audienceKey=key} else {trendKey=key}
            tab=destination
        } label:{
            VStack(alignment:.leading,spacing:5){
                Text(title).font(.system(size:12,weight:.semibold)).foregroundStyle(muted).lineLimit(1)
                    .padding(.bottom,6)
                Text(values[key] ?? "—").font(.system(size:18,weight:.bold)).lineLimit(1).minimumScaleFactor(0.6)
                comparison(key)
            }.redacted(reason:readingSummary && values[key]==nil ? .placeholder:[])
             .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                .padding(16).background(card,in:RoundedRectangle(cornerRadius:12))
        }.buttonStyle(TouchStyle())
    }
    private var grid:some View {
        GeometryReader{g in
            HStack(spacing:13){
                viewsCard.frame(width:(g.size.width-13)*0.563)
                VStack(spacing:13){
                    if values["total"] != nil || readingSummary {compactCard("total","Followers",destination:3)}
                    else {compactCard("visits","Profile visits",destination:1)}
                    if values["net"] != nil || readingSummary {compactCard("net","Net followers",destination:3)}
                    else if values["follows"] != nil {compactCard("follows","New followers",destination:3)}
                    else {compactCard("interactions","Interactions",destination:1)}
                }
            }
        }.frame(height:207)
    }
    private func tile(_ name:String,_ icon:String,action:@escaping ()->Void)->some View {
        Button(action:action) {
            VStack(alignment:.leading,spacing:4) {
                Text(name).font(.system(size:14,weight:.semibold)).lineLimit(2).minimumScaleFactor(0.75)
                    .multilineTextAlignment(.leading)
                Spacer(minLength:1)
                Image(systemName:icon).font(.system(size:17,weight:.medium))
            }.padding(12).frame(maxWidth:.infinity,minHeight:85,maxHeight:85,alignment:.leading)
                .background(card,in:RoundedRectangle(cornerRadius:12))
        }.buttonStyle(.plain)
    }
    private var tools:some View {
        VStack(alignment:.leading,spacing:17) {
            Button{displayTools=true} label:{
                HStack {
                    Text("Tools").font(.system(size:17,weight:.bold));Spacer()
                    Image(systemName:"chevron.right").font(.headline).foregroundStyle(muted)
                }
            }.buttonStyle(.plain)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:13),count:3),spacing:13){
                tile("Trends","chart.xyaxis.line"){trendKey="views";tab=1}
                tile("Content mix","chart.line.uptrend.xyaxis"){contentScope="mix";contentKind="all";selection="views";tab=2}
                tile("Audience","person.2"){tab=3}
                tile("Interactions","heart"){contentScope="mix";contentKind="all";selection="interactions";tab=2}
                if reportOwner==DashboardSeries.owner("/"+Route.creator+"/") {
                    tile(hasMeta ? "Meta settings":"Connect Meta",hasMeta ? "checkmark.circle":"link"){connect=true}
                } else {tile("Refresh data","arrow.clockwise",action:{refresh()})}
                tile("Date range","calendar"){showPeriod=true}
                if let report,!report.business.isEmpty,failedSync {
                    tile("Business Suite","building.2"){suiteLogin=true}
                }
            }
        }.padding(16).padding(.top,6).background(surface,in:RoundedRectangle(cornerRadius:16))
    }
    @State private var showPeriod=false
    private func metrics(_ ids:[String])->some View {
        VStack(spacing:0) {
            ForEach(rows,id:\.0){key,title in
                if ids.contains(key),let value=values[key] {
                    HStack {Text(title);Spacer();Text(value).fontWeight(.semibold).monospacedDigit()}
                        .padding(.vertical,15)
                    Divider()
                }
            }
        }
    }
    private var toolList:some View {
        NavigationStack {
            List {
                Section("Your core tools"){
                    Button {displayTools=false;tab=1;trendKey="views"} label:{Label("Performance",systemImage:"chart.xyaxis.line")}
                    Button {displayTools=false;tab=2;contentScope="all";contentKind="all";selection="views"} label:{Label("Content",systemImage:"square.grid.2x2")}
                    Button {displayTools=false;tab=3;audienceKey="follows"} label:{Label("Audience",systemImage:"person.2")}
                }
                Section("Report"){
                    Button {displayTools=false;refresh()} label:{Label("Refresh data",systemImage:"arrow.clockwise")}
                    ShareLink(item:summaryText){Label("Share summary",systemImage:"square.and.arrow.up")}
                }
            }.foregroundStyle(.primary).navigationTitle("Tools").navigationBarTitleDisplayMode(.inline)
              .toolbar{ToolbarItem(placement:.cancellationAction){Button("Done"){displayTools=false}}}
        }.presentationDetents([.medium,.large])
    }
    private var graphKeys:[String] {
        tab==3 ? ["total","follows","reach"]:["views","reach","interactions","visits","clicks"]
    }
    private var choices:[(String,String)] {
        graphKeys.compactMap{key in series(key).drawable ? rows.first{$0.0==key}:nil}
    }
    private func metricCard(_ key:String,_ title:String,chosen:Bool)->some View {
        let label=series(key).card(metric:key,total:values[key])
        return Button{
            if tab==3 {audienceKey=key} else {trendKey=key}
        } label:{
            VStack(alignment:.leading,spacing:5){
                Text(key=="total" ? "Followers":title).font(.system(size:12,weight:.semibold)).foregroundStyle(muted).lineLimit(1).minimumScaleFactor(0.7).padding(.bottom,5)
                if let label {
                    Text(label.value).font(.system(size:18,weight:.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                    if !label.note.isEmpty {Text(label.note).font(.caption2).foregroundStyle(muted)}
                    else {comparison(key)}
                }
            }.padding(16).frame(width:152,height:97,alignment:.topLeading)
                .background(card,in:RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(chosen ? Color.primary:.clear,lineWidth:2))
        }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected:[]).id(key)
    }
    private var metricDeck:some View {
        let cards=choices
        let preferred=tab==3 ? audienceKey:trendKey
        let key=cards.first{$0.0==preferred}?.0 ?? cards.first?.0 ?? ""
        let window=series(key)
        let fields=tab==3 ? ["total","follows","unfollows","net","engaged","reach"]:["views","interactions","reach","clicks","visits"]
        let summaries=fields.filter{id in values[id] != nil && !cards.contains{$0.0==id}}
        return VStack(alignment:.leading,spacing:14) {
            if !cards.isEmpty {
                ScrollViewReader{scroll in
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(spacing:10) {
                            ForEach(cards,id:\.0){id,label in metricCard(id,label,chosen:key==id)}
                        }.padding(.horizontal,16)
                    }.padding(.horizontal,-16)
                    .onAppear{if key != cards.first?.0 {scroll.scrollTo(key,anchor:.leading)}}
                    .onChange(of:key){id in
                        withAnimation(reduceMotion ? nil:.easeOut(duration:0.22)){scroll.scrollTo(id,anchor:.center)}
                    }
                }
                TrendPlot(window:window,metric:key,color:pink,mini:false).id(key+String(days))
                if window.samples.count<days {
                    Text(key=="total" ? "Recorded when you open your dashboard." : "Chart · \(window.samples.count) of \(days) days available. Missing days are omitted.")
                        .font(.caption).foregroundStyle(muted)
                }
            }
            if !summaries.isEmpty {
                VStack(alignment:.leading,spacing:2) {
                    Text("Summary").font(.headline)
                    metrics(summaries)
                }.padding(.top,4)
            } else if cards.isEmpty {
                Text("No measurements for this period.").font(.footnote).foregroundStyle(muted)
            }
        }
    }
    private func sectionTitle(_ title:String)->some View {
        Button{chartHelp=true} label:{
            HStack(spacing:7){
                Text(title).font(.system(size:17,weight:.bold))
                Image(systemName:"info.circle").font(.system(size:14,weight:.medium))
            }
        }.buttonStyle(.plain)
    }
    private func distribution(_ title:String,_ list:[ShareSlice])->some View {
        VStack(alignment:.leading,spacing:15){
            if !list.isEmpty {
                sectionTitle(title)
                ForEach(list){item in
                    VStack(alignment:.leading,spacing:4){
                        Text(item.title).font(.system(size:14,weight:.medium))
                        HStack(spacing:11){
                            GeometryReader{g in
                                ZStack(alignment:.leading) {
                                    Capsule().fill(card)
                                    RoundedRectangle(cornerRadius:2).fill(item.tint)
                                        .frame(width:g.size.width*item.value)
                                }
                            }.frame(height:8)
                            Text(item.raw).font(.system(size:14,weight:.semibold)).monospacedDigit()
                                .frame(minWidth:48,alignment:.trailing)
                        }
                    }.accessibilityElement(children:.combine)
                }
            }
        }
    }
    private func formatRows(_ group:String,audience:Bool)->[ShareSlice] {
        mix(group,audience:audience).enumerated().map {index,item in
            ShareSlice(id:item.id,title:item.title,raw:item.raw,value:item.value,tint:audience && index>0 ? Color(red:0.54,green:0,blue:0.48):pink)
        }
    }
    private var demographics:[ShareSlice] {
        [("women","Women"),("men","Men")].compactMap{key,title in
            guard let text=values[key],let share=DashboardSeries.fraction(text) else{return nil}
            return ShareSlice(id:key,title:title,raw:text,value:share,tint:key=="women" ? pink:Color(red:0.54,green:0,blue:0.48))
        }
    }
    private var breakdowns:some View {
        VStack(alignment:.leading,spacing:30){
            if tab==1 {
                distribution("Views by content type",formatRows("views",audience:false))
                metrics(["viewers","activity","taps"])
                distribution("Interactions by content type",formatRows("interactions",audience:false))
                if let library {
                    let daily=library.publications(days:days)
                    if daily.count>1 {
                        VStack(alignment:.leading,spacing:9) {
                            Text("Reels published per day").font(.headline)
                            TrendPlot(window:TrendWindow(metric:"published",days:days,daily:daily,now:Date(timeIntervalSince1970:library.updated)),metric:"published",color:pink,mini:false).id(days)
                            Text("Imported from Meta · "+Date(timeIntervalSince1970:library.updated).formatted(date:.abbreviated,time:.shortened))
                                .font(.caption).foregroundStyle(muted)
                        }
                    }
                }
                if !mix("views",audience:false).isEmpty && !mix("interactions",audience:false).isEmpty {
                    ContentBars(views:mix("views",audience:false),interactions:mix("interactions",audience:false),focus:$compare)
                }
                metrics(["likes","comments","saves","shares"])
            } else {
                if !demographics.isEmpty {distribution("Gender",demographics)}
                let ages=["13-17","18-24","25-34","35-44","45-54","55-64","65+"].compactMap{ age -> ShareSlice? in
                    guard let raw=values["age"+age],let share=DashboardSeries.fraction(raw) else{return nil}
                    return ShareSlice(id:age,title:age,raw:raw,value:share,tint:pink)
                }
                if !ages.isEmpty {distribution("Age range",ages)}
                distribution("Views by audience",formatRows("views",audience:true))
                distribution("Interactions by audience",formatRows("interactions",audience:true))
                let hours=stride(from:0,to:24,by:3).compactMap{values["hour"+String($0)].flatMap(DashboardSeries.count)}
                if hours.count==8 {
                    sectionTitle("Follower active times")
                    ActiveHours(hours:hours,pink:pink)
                }
            }
        }.padding(.horizontal,16).padding(.vertical,21).frame(maxWidth:.infinity,alignment:.leading)
            .background(surface,in:RoundedRectangle(cornerRadius:13))
    }
    @State private var compare="reels"
    private var formats:[(String,String)] {
        [("all","All content")]+parts.prefix(3).filter{values["views_"+$0.0] != nil || values["interactions_"+$0.0] != nil}
    }
    private var formatMenu:some View {
        Menu{
            Picker("Content type",selection:$contentKind) {
                ForEach(formats,id:\.0){key,name in Text(name).tag(key)}
            }
        } label:{
            HStack(spacing:5){
                Text(formats.first{$0.0==contentKind}?.1 ?? "All content").font(.system(size:17,weight:.bold))
                Image(systemName:"chevron.down").font(.caption.bold())
            }.foregroundStyle(.primary)
        }
    }
    private let scopes=[("all","All reels"),("feed","Feed reels"),("trial","Trial reels"),("mix","Content mix")]
    @ViewBuilder private var contentFilter:some View {
        if library != nil {
            Menu {
                Picker("Content",selection:$contentScope){
                    ForEach(scopes,id:\.0){key,title in Text(title).tag(key)}
                }
            } label:{
                HStack(spacing:5){
                    Text(scopes.first{$0.0==contentScope}?.1 ?? "All reels").font(.system(size:16,weight:.bold)).foregroundStyle(Color.primary)
                    Image(systemName:"chevron.down").font(.caption.bold())
                }.foregroundStyle(.primary)
            }
        } else {formatMenu}
    }
    @ViewBuilder private var contentPanel:some View {
        if let library,contentScope != "mix" {
            CreatorContentList(index:library,scope:contentScope,days:days)
        } else {
            if library != nil {formatMenu}
            contentMix
        }
    }
    private var contentMix:some View {
        let group=available.contains(selection) ? selection : available.first ?? "views"
        let all=mix(group,audience:false)
        let subset=all.filter{contentKind=="all" || $0.id==contentKind}
        return VStack(alignment:.leading,spacing:19) {
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:8){
                    ForEach(available,id:\.self){item in
                        Button{selection=item} label:{
                            Text(item=="views" ? "Views":"Interactions").font(.system(size:13,weight:.semibold))
                                .padding(.horizontal,14).frame(height:39)
                                .background(group==item ? card:surface,in:Capsule())
                                .overlay(Capsule().strokeBorder(group==item ? .clear:muted.opacity(0.3)))
                        }.buttonStyle(.plain)
                    }
                }
            }
            if contentKind=="all" && series(group).drawable {
                TrendPlot(window:series(group),metric:group,color:pink,mini:false).id(group+String(days))
            }
            if !subset.isEmpty {
                distribution(group=="views" ? "Share of views":"Share of interactions",subset)
            } else if !series(group).drawable {Text("No breakdown for this selection.").foregroundStyle(muted)}
            if contentKind=="all" {metrics(["likes","comments","shares","saves"])}
        }
    }
    private var panel:some View {
        VStack(alignment:.leading,spacing:10){
            HStack{
                if tab==2 {contentFilter}
                else {Text(tab==0 ? "Summary":"All content").font(.system(size:16,weight:.bold))}
                Spacer();rangeMenu
            }
            if tab==2 && library != nil && contentScope != "mix" {
                contentPanel
            } else if waiting {
                LoadingLayout(kind:.insights).frame(maxWidth:.infinity,minHeight:220)
            } else if values.isEmpty && daily.isEmpty {
                VStack(spacing:18) {
                    Text(issue ?? "Couldn’t load insights. Check your professional account and try again.")
                        .multilineTextAlignment(.center)
                    Button("Try again",action:{refresh()}).buttonStyle(.bordered)
                    if report != nil {dailyStatus}
                }.frame(maxWidth:.infinity,minHeight:220)
            } else {
                if tab==0 {grid}
                else if tab==2 {contentPanel}
                else {metricDeck}
                if tab != 2 {dailyStatus}
                if !verified && !instagram.isEmpty {Text("Other Instagram metrics • Dates unconfirmed").font(.caption).foregroundStyle(muted)}
            }
        }.padding(.horizontal,16).padding(.top,16).padding(.bottom,16).background(surface,in:RoundedRectangle(cornerRadius:13))
    }
    var body:some View {
        VStack(spacing:0){
            header
            tabsRow
            ScrollView {
                VStack(spacing:8) {
                    panel
                    if !values.isEmpty || !daily.isEmpty {
                        if tab==0 {tools}
                        if tab==1 || tab==3 {breakdowns}
                    }
                }.background(card)
            }.id(tab).refreshable{refresh()}
        }.background(surface.ignoresSafeArea())
        .background {
            GeometryReader { _ in
                if let worker=syncPage {WebSurface(web:worker.web).frame(width:1150,height:2600).opacity(0).allowsHitTesting(false).accessibilityHidden(true)}
                WebSurface(web:page.web).frame(width:1100,height:1200).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
            }.clipped()
        }
        .environment(\.layoutDirection,.leftToRight)
        .onChange(of:days){_ in contentKind="all";refresh(reset:true)}
        .sheet(isPresented:$displayTools){toolList}
        .sheet(isPresented:$connect,onDismiss:{refresh()}) {ReelConnection()}
        .sheet(isPresented:$suiteLogin,onDismiss:{refresh()}) {
            if let report,!report.business.isEmpty{MetaConnection(url:report.url)}
        }
        .task(id:syncTicket){if let ticket=syncTicket {await syncDaily(ticket)}}
        .alert("About these charts",isPresented:$chartHelp){
            Button("OK",role:.cancel){}
        } message:{
            Text("Bars show the percentages reported by Instagram. Missing categories are omitted. Drag across the line to inspect reported daily values.")
        }
        .task(id:generation){await read()}
        .onChange(of:phase){new in
            if new == .active && !connect && !suiteLogin {refresh()}
        }
        .onReceive(Timer.publish(every:15,on:.main,in:.common).autoconnect()){now in
            guard phase == .active,!connect,!suiteLogin else{return}
            if DailyReport.end(now) != DailyReport.end(lastAttempt) ||
               (!syncing && !readingSummary && now.timeIntervalSince(lastAttempt)>=300) {refresh()}
        }
        .onDisappear{page.web.stopLoading()}
        .alert("About your dashboard",isPresented:$info){
            Button("OK",role:.cancel){}
        } message:{
            Text("QuietGram reads your Instagram insights on this iPhone. Bars show percentage shares. Daily counts use Meta reporting dates in Pacific time. Gaps are unreported dates. Reach is unique across a period and cannot be summed. Follows counts new follows, not net changes. Total followers is measured when you open this report.")
        }
        .confirmationDialog("Date range",isPresented:$showPeriod,titleVisibility:.visible){
            ForEach(ProfessionalRoute.periods,id:\.self){d in Button("\(d) days"){days=d}}
            Button("Cancel",role:.cancel){}
        }
    }
}

private struct ShareSlice:Identifiable {
    let id:String
    let title:String
    let raw:String
    let value:Double
    let tint:Color
}

private struct ContentBars:View {
    let views:[ShareSlice]
    let interactions:[ShareSlice]
    @Binding var focus:String
    private let pink=Color(red:0.96,green:0,blue:0.79)
    private let violet=Color(red:0.47,green:0.19,blue:0.96)
    private var categories:[ShareSlice]{views+interactions.filter{x in !views.contains{$0.id==x.id}}}
    private func column(_ slice:ShareSlice?,_ tint:Color)->some View {
        GeometryReader {g in
            VStack(spacing:0){
                Spacer(minLength:0)
                if let slice {
                    Text(slice.raw).font(.system(size:11,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.55)
                        .padding(.bottom,4).frame(maxWidth:.infinity)
                    RoundedRectangle(cornerRadius:5).fill(tint)
                        .frame(width:min(30,g.size.width),height:max(0,(g.size.height-23)*slice.value))
                }
            }.frame(width:g.size.width,height:g.size.height)
        }.accessibilityHidden(true)
    }
    private func legend(_ label:String,_ tint:Color)->some View {
        HStack(spacing:5){Circle().fill(tint).frame(width:8,height:8);Text(label).font(.caption.weight(.medium))}
    }
    var body:some View {
        let chosen=categories.first{$0.id==focus} ?? categories.first
        VStack(alignment:.leading,spacing:14) {
            Text("Share by format").font(.headline)
            HStack(spacing:16){legend("Views",pink);legend("Interactions",violet)}
            HStack(spacing:6){
                ForEach(categories){item in
                    let v=views.first{$0.id==item.id}
                    let i=interactions.first{$0.id==item.id}
                    Button {focus=item.id} label:{
                        VStack(spacing:7){
                            HStack(spacing:1){
                                column(v,pink);column(i,violet)
                            }.frame(height:137)
                            Text(item.title).font(.caption.weight(.semibold))
                        }.padding(.vertical,7).frame(maxWidth:.infinity)
                        .background(pink.opacity(chosen?.id==item.id ? 0.07:0),in:RoundedRectangle(cornerRadius:12))
                    }.buttonStyle(.plain).accessibilityValue("Views \(v?.raw ?? "unavailable"), interactions \(i?.raw ?? "unavailable")")
                }
            }.background(alignment:.bottom){
                VStack(spacing:0){ForEach(0..<3,id:\.self){_ in Divider();Spacer()};Divider()}.frame(height:114).padding(.bottom,29)
            }
            if let item=chosen {
                let v=views.first{$0.id==item.id}?.raw ?? "—"
                let i=interactions.first{$0.id==item.id}?.raw ?? "—"
                Text("\(item.title) · \(v) of views · \(i) of interactions").font(.footnote.weight(.medium)).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
}

private struct TrendPlot:View {
    let window:TrendWindow
    let metric:String
    let color:Color
    let mini:Bool
    @State private var focus:Date?
    private var samples:[DashboardSample]{window.samples}
    private func stamp(_ d:Date)->String {
        let format=DateFormatter()
        format.locale=Locale(identifier:"en_GB")
        format.dateFormat=mini ? "d MMM":"MMM d"
        return format.string(from:d)
    }
    private var bounds:ClosedRange<Double> {
        let values=samples.compactMap{$0.counts[metric].map(Double.init)}
        let low=values.min() ?? 0,high=values.max() ?? 0
        let pad=ceil(max(2,(high-low)*0.08,high==low ? abs(high)*0.03:0))
        if metric != "total" && low>=0 && high>0 {return 0...max(2,high)}
        return (low<0 ? low-pad:max(0,low-pad))...(high+pad)
    }
    private func plot(_ first:Date,_ last:Date)->some View {
        let gap=86400.0
        let start=first==last ? first.addingTimeInterval(-gap):first
        let end=first==last ? last.addingTimeInterval(gap):last
        let levels=[bounds.lowerBound,((bounds.lowerBound+bounds.upperBound)/2).rounded(),bounds.upperBound]
        return Chart {
            ForEach(samples){point in
                if let count=point.counts[metric] {
                    LineMark(x:.value("Date",point.day),y:.value("Total",Double(count)),series:.value("Run",window.segments[point.day] ?? 0))
                        .interpolationMethod(.linear)
                        .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth:mini ? 2.5:3.5,lineCap:.round,lineJoin:.round))
                    if window.isolated.contains(point.day) || samples.count<=2 || point.day==focus {
                        PointMark(x:.value("Date",point.day),y:.value("Total",Double(count)))
                            .symbolSize(focus==point.day ? 88:(samples.count==1 ? 64:25)).foregroundStyle(color)
                    }
                }
            }
            if let focus,!mini {
                RuleMark(x:.value("Selected",focus)).foregroundStyle(color.opacity(0.32))
            }
        }
        .chartXScale(domain:start...end,range:.plotDimension(startPadding:6,endPadding:6))
        .chartYScale(domain:bounds,range:.plotDimension(startPadding:7,endPadding:7))
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position:.leading,values:levels) { value in
                if !mini || samples.count==1 {AxisGridLine(stroke:StrokeStyle(lineWidth:0.7)).foregroundStyle(Color.secondary.opacity(0.22))}
                if !mini,let n=value.as(Double.self) {
                    AxisValueLabel {Text(n.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))).font(.caption2).foregroundStyle(.secondary)}
                }
            }
        }.frame(height:mini ? 80:145)
    }
    var body:some View {
        if let last=samples.last {
            let start=samples.first?.day ?? window.start,end=last.day
            let selected=focus ?? last.day
            let value=samples.first{$0.day==selected}?.counts[metric]
            VStack(alignment:.leading,spacing:7){
                if !mini {
                    HStack{
                        Text(value?.formatted() ?? "No data").font(.headline).monospacedDigit()
                        Spacer()
                        Text(stamp(selected)).font(.footnote).foregroundStyle(.secondary)
                    }.opacity(focus==nil ? 0:1)
                }
                if mini || samples.count==1 {plot(start,end)}
                else {
                    plot(start,end).chartOverlay { proxy in
                        GeometryReader { geo in
                            Rectangle().fill(.clear).contentShape(Rectangle())
                                .gesture(DragGesture(minimumDistance:0).onChanged{ touch in
                                    let x=touch.location.x-geo[proxy.plotAreaFrame].minX
                                    if let date:Date=proxy.value(atX:x) {
                                        let day=Calendar.current.startOfDay(for:date.addingTimeInterval(43200))
                                        focus=min(end,max(start,day))
                                    }
                                })
                        }
                    }
                }
                HStack {
                    if samples.count==1 {
                        Spacer()
                        Text(stamp(start))
                        Spacer()
                    } else {
                        Text(stamp(start))
                        Spacer()
                        if !mini && samples.count>2 {
                            Text(stamp(Calendar.current.startOfDay(for:start.addingTimeInterval(end.timeIntervalSince(start)/2))))
                            Spacer()
                        }
                        Text(stamp(end))
                    }
                }.lineLimit(1).minimumScaleFactor(0.7).font(.caption).foregroundStyle(.secondary)
            }.onChange(of:end){_ in focus=nil}
        }
    }
}

private struct ActiveHours:View {
    let hours:[Int]
    let pink:Color
    let labels=["12a","3a","6a","9a","12p","3p","6p","9p"]
    @State private var focus:Int?
    var body:some View {
        let maxCount=max(1,hours.max() ?? 0)
        VStack(spacing:9){
            HStack(alignment:.bottom,spacing:5) {
                ForEach(hours.indices,id:\.self){i in
                    Button{focus=i} label:{
                        VStack(spacing:8) {
                            Spacer(minLength:0)
                            RoundedRectangle(cornerRadius:6).fill(pink.opacity(focus==nil || focus==i ? 1:0.48))
                                .frame(height:160*CGFloat(hours[i])/CGFloat(maxCount))
                            Text(labels[i]).font(.caption).foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityValue(hours[i].formatted())
                }
            }.frame(height:190)
            if let focus {Text(labels[focus]+" · "+hours[focus].formatted()).font(.footnote.bold())}
        }
    }
}

private struct CreatorContentList:View {
    let index:CreatorIndex
    let scope:String
    let days:Int
    @State private var sort="Latest"
    @State private var playing:CreatorClip?
    private func value(_ clip:CreatorClip,_ key:String)->Int? {
        switch key {
        case "Views":return clip.views
        case "Likes":return clip.likes
        case "Comments":return clip.comments
        default:return nil
        }
    }
    private var entries:[CreatorClip] {
        let cal=Calendar.current,now=Date()
        let start=cal.date(byAdding:.day,value:1-days,to:cal.startOfDay(for:now))!
        return index.items.filter{
            $0.date>=start && $0.date<=now && (scope=="all" || (scope=="trial" ? $0.inTrials:$0.inHome))
        }.sorted{a,b in
            let x=value(a,sort) ?? -1,y=value(b,sort) ?? -1
            return x==y ? a.posted>b.posted : x>y
        }
    }
    private func row(_ clip:CreatorClip)->some View {
        let primary=sort=="Latest" ? (clip.views != nil ? "Views":"Likes"):sort
        return Button{playing=clip} label:{
            HStack(spacing:11){
                ZStack {
                    Color.secondary.opacity(0.12)
                    if let data=clip.cover,let image=CoverPool.image(data) {
                        Image(uiImage:image).resizable().scaledToFill()
                    } else {Image(systemName:"play.rectangle")}
                }.frame(width:42,height:56).clipShape(RoundedRectangle(cornerRadius:5))
                VStack(alignment:.leading,spacing:4){
                    Text(clip.caption.isEmpty ? "Reel":clip.caption.replacingOccurrences(of:"\n",with:" "))
                        .font(.system(size:14,weight:.medium)).lineLimit(1)
                    HStack(spacing:6){
                        Text(clip.date,format:.dateTime.month(.abbreviated).day())
                        if clip.inTrials {Text(clip.knownTrial ? "Trial":"Off feed")}
                        if primary != "Likes",let n=clip.likes {Label(n.formatted(),systemImage:"heart")}
                        if primary != "Comments",let n=clip.comments {Label(n.formatted(),systemImage:"bubble.right")}
                    }.font(.system(size:12)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                }.frame(maxWidth:.infinity,alignment:.leading)
                if let n=value(clip,primary) {
                    VStack(alignment:.trailing,spacing:3){
                        Text(n.formatted()).font(.system(size:16,weight:.bold))
                        Text(primary).font(.system(size:12)).foregroundStyle(.secondary)
                    }.fixedSize()
                }
            }.frame(minHeight:73).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    var body:some View {
        let items=entries
        let keys=["Latest","Views","Likes","Comments"].filter{key in key=="Latest" || items.contains{value($0,key) != nil}}
        VStack(alignment:.leading,spacing:6){
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:8) {
                    ForEach(keys,id:\.self){key in
                        Button{sort=key} label:{
                            Text(key).font(.system(size:13,weight:.semibold))
                                .padding(.horizontal,15).frame(height:38)
                                .background(Color.secondary.opacity(sort==key ? 0.15:0),in:Capsule())
                                .overlay(Capsule().strokeBorder(Color.secondary.opacity(sort==key ? 0:0.3)))
                        }.buttonStyle(.plain)
                    }
                }
            }
            if scope=="trial" {Text("Off feed includes reels without a confirmed trial label.").font(.caption).foregroundStyle(.secondary)}
            if items.isEmpty {Text("No imported reels in this period.").foregroundStyle(.secondary).padding(.vertical,20)}
            LazyVStack(spacing:0){ForEach(items){clip in row(clip)}}
            Text("Imported \(Date(timeIntervalSince1970:index.updated).formatted(date:.abbreviated,time:.shortened))").font(.caption).foregroundStyle(.secondary)
        }.onChange(of:keys){new in if !new.contains(sort){sort="Latest"}}
        .fullScreenCover(item:$playing){clip in CreatorPlayer(clip:clip)}
    }
}

private let trialBlue=Color(red:0.27,green:0.30,blue:0.97)

private struct TrialPlayer:View {
    let clip:CreatorClip
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var muted=true
    @State private var showing:Panel?
    @State private var afterSheet:Panel?
    @ObservedObject private var counts=ReelCounts.shared
    private enum Panel:String,Identifiable {
        case summary,report,post,studio
        var id:String {rawValue}
    }
    private var views:Int? { counts.values[clip.code] ?? clip.views }
    private var top:some View {
        HStack {
            Button{dismiss()}label:{Image(systemName:"chevron.left").frame(width:44,height:44)}.accessibilityLabel("Back")
            Spacer()
            Text(clip.knownTrial ? "Trial reels":"My reels").font(.system(size:16,weight:.bold))
            Spacer()
            Button{showing = .studio}label:{Image(systemName:"plus").frame(width:44,height:44)}.accessibilityLabel("Create trial reel")
        }.font(.system(size:22)).padding(.horizontal,13)
    }
    private func action(_ symbol:String,_ name:String,_ number:Int?=nil)->some View {
        Button {showing = .post} label:{
            VStack(spacing:4){
                Image(systemName:symbol).font(.system(size:22,weight:.medium))
                if let number,number>0 {Text(number.formatted()).font(.caption.bold())}
            }.frame(width:42).frame(minHeight:44)
        }.accessibilityLabel(name+" in Instagram post")
    }
    private var rail:some View {
        VStack(spacing:4){
            Button{muted.toggle()}label:{
                Image(systemName:muted ? "speaker.slash.fill":"speaker.wave.2.fill")
                    .font(.system(size:14)).frame(width:31,height:31).background(.black.opacity(0.32),in:Circle()).frame(width:44,height:44)
            }.accessibilityLabel(muted ? "Unmute":"Mute")
            action("heart","Like",clip.likes)
            action("bubble.right","Comment",clip.comments)
            action("arrow.2.squarepath","Repost")
            ShareLink(item:clip.url){Image(systemName:"paperplane").font(.system(size:22)).frame(width:44,height:44)}.accessibilityLabel("Share link")
            action("bookmark","Save")
            Menu {
                Button("Open reel in Instagram"){UIApplication.shared.open(clip.url)}
                Button("View insights"){showing = .report}
                Button("Copy link"){UIPasteboard.general.url=clip.url}
            }label:{Image(systemName:"ellipsis").font(.title3).frame(width:44,height:44)}.accessibilityLabel("More")
        }.shadow(color:.black.opacity(0.45),radius:3)
    }
    private var footer:some View {
        HStack(spacing:12){
            Button{showing = .report}label:{
                Label("Insights",systemImage:"chart.bar.xaxis")
                    .font(.system(size:12,weight:.semibold)).foregroundStyle(.black)
                    .padding(.horizontal,13).frame(height:34).background(.white,in:Capsule())
            }
            Spacer()
            if let views {
                Button{showing = .summary}label:{
                    VStack(spacing:4){Image(systemName:"eye");Text(views.formatted()).lineLimit(1)}
                }.accessibilityLabel("\(views) views")
            }
            Button{showing = .summary}label:{
                VStack(spacing:4){
                    Image(systemName:"play.rectangle.on.rectangle").font(.system(size:16))
                    Text(clip.knownTrial ? "Trial insights":"Insights").lineLimit(1)
                }.frame(minHeight:44)
            }
        }.font(.system(size:11,weight:.medium)).padding(.horizontal,16).padding(.vertical,5)
        .background(Color(white:0.055))
    }
    private var overlay:some View {
        HStack(alignment:.bottom,spacing:6){
            VStack(alignment:.leading,spacing:7){
                Button{showing = .post}label:{
                    HStack(spacing:8){
                        Image(systemName:"person.crop.circle.fill").font(.system(size:32))
                        Text(Route.creator).font(.system(size:14,weight:.semibold))
                    }
                }
                if !clip.caption.isEmpty {
                    Button{showing = .post}label:{
                        Text(clip.caption).font(.system(size:14)).multilineTextAlignment(.leading).lineLimit(2)
                    }
                }
            }.padding(.bottom,19).shadow(radius:3)
            Spacer(minLength:0)
            rail
        }.padding(.leading,16).padding(.trailing,6)
    }
    var body:some View {
        VStack(spacing:0){
            ZStack {
                GeometryReader{geo in
                    if let bytes=clip.cover,let cover=CoverPool.image(bytes){
                        Image(uiImage:cover).resizable().scaledToFill().frame(width:geo.size.width,height:geo.size.height).clipped()
                    }
                }
                FeedMovie(post:PersonalPost(code:clip.code,image:nil,clip:clip,caption:clip.caption),
                          open:{showing = .post},visible:phase == .active && showing==nil,muted:$muted,immersive:true)
                LinearGradient(stops:[.init(color:.black.opacity(0.29),location:0),.init(color:.clear,location:0.22),.init(color:.clear,location:0.63),.init(color:.black.opacity(0.67),location:1)],startPoint:.top,endPoint:.bottom).allowsHitTesting(false)
                VStack{top;Spacer();overlay}
            }.clipped()
            footer
        }.background(Color.black.ignoresSafeArea()).buttonStyle(.plain).foregroundStyle(.white)
        .environment(\.layoutDirection,.leftToRight)
        .sheet(isPresented:Binding(get:{showing == .summary},set:{if !$0 && showing == .summary {showing=nil}}),onDismiss:{
            if let next=afterSheet{afterSheet=nil;showing=next}
        }){
            QuickTrialReport(clip:clip,initialViews:views,more:{afterSheet = .report;showing=nil})
        }
        .fullScreenCover(item:Binding(get:{showing == .summary ? nil:showing},set:{showing=$0})){page in
            switch page{
            case .report: if let ref=ReelRef(clip.code){ReelInsights(ref:ref,initial:clip)}
            case .post: CreatorPost(clip:clip)
            case .studio: ReelStudio(trial:true)
            case .summary: EmptyView()
            }
        }
    }
}

private struct QuickTrialReport:View {
    let clip:CreatorClip
    let initialViews:Int?
    let more:()->Void
    @StateObject private var source=ReelSource()
    @State private var fresh=[String:String]()
    @State private var loading=true
    @State private var explain=false
    private var metrics:[(String,String,String?)]{
        [("eye","Views",fresh["views"] ?? initialViews?.formatted()),
         ("heart.fill","Likes",fresh["likes"] ?? clip.likes?.formatted()),
         ("bubble.right.fill","Comments",fresh["comments"] ?? clip.comments?.formatted()),
         ("paperplane.fill","Shares",fresh["shares"] ?? clip.snapshot?["shares"])]
    }
    var body:some View {
        ScrollView{
            VStack(spacing:0){
                ZStack{
                    ForEach(0..<12,id:\.self){i in
                        Capsule().fill(Color(hue:0.83+Double(i)/100,saturation:0.7,brightness:0.93))
                            .frame(width:2,height:6).offset(y:-25).rotationEffect(.degrees(Double(i)*30))
                    }
                    Image(systemName:"play.rectangle").font(.system(size:26,weight:.semibold))
                        .foregroundStyle(LinearGradient(colors:[.orange,.pink,.purple],startPoint:.top,endPoint:.bottom))
                }.frame(width:58,height:58).padding(.top,31).accessibilityHidden(true)
                Text(clip.knownTrial ? "Trial reel insights":"Reel insights").font(.headline).padding(.top,11)
                HStack(spacing:0){
                    ForEach(metrics,id:\.1){symbol,name,value in
                        VStack(spacing:5){
                            Image(systemName:symbol).font(.system(size:15))
                            Text(value ?? "—").font(.system(size:16)).lineLimit(1)
                        }.frame(maxWidth:.infinity).accessibilityElement(children:.ignore).accessibilityLabel(name+" "+(value ?? "unavailable"))
                    }
                }.padding(.horizontal,42).padding(.vertical,22)
                if let date=clip.observedDate,fresh["views"]==nil && initialViews==clip.views {
                    Text("Captured "+date.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)
                } else if !clip.knownTrial {
                    Text("Off feed · Trial status unconfirmed").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(loading ? "Checking Instagram…":fresh.isEmpty ? "Last available figures":"Reel insights from Instagram").font(.caption).foregroundStyle(.secondary)
                }
                Divider().padding(.vertical,12)
                Button{explain=true}label:{
                    Text(clip.knownTrial ? "Share to everyone":"Open in Instagram").font(.system(size:15,weight:.semibold))
                        .foregroundStyle(.white).frame(maxWidth:.infinity,minHeight:44).background(trialBlue,in:RoundedRectangle(cornerRadius:11))
                }.padding(.horizontal,16)
                Button(action:more){Text("View more insights").font(.system(size:15,weight:.semibold)).foregroundStyle(trialBlue).frame(maxWidth:.infinity,minHeight:54)}
            }
        }.buttonStyle(.plain).environment(\.layoutDirection,.leftToRight)
        .presentationDetents([.height(372),.large]).presentationDragIndicator(.visible)
        .alert("Open in Instagram?",isPresented:$explain){
            Button("Open Instagram"){UIApplication.shared.open(clip.url)}
            Button("Cancel",role:.cancel){}
        }message:{Text("Open the original reel and choose Share to everyone there if available. Nothing is shared automatically.")}
        .background{if loading {WebSurface(web:source.web).frame(width:1160,height:1170).opacity(0).allowsHitTesting(false).accessibilityHidden(true)}}
        .task{
            guard let ref=ReelRef(clip.code) else{return}
            await source.load(ref){data in
                fresh=data
                if let raw=data["views"],let n=DashboardSeries.count(raw){ReelCounts.shared.update(code:clip.code,count:n)}
            }
            if !Task.isCancelled{loading=false}
        }
    }
}

private struct CreatorPlayer:View {
    let clip:CreatorClip
    var body:some View {
        if clip.inTrials {TrialPlayer(clip:clip)}
        else {RegularCreatorPlayer(clip:clip)}
    }
}
private struct RegularCreatorPlayer:View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var detail:ReelRef?
    @State private var expanded=false
    @State private var muted=true
    let clip:CreatorClip
    var body:some View {
        VStack(spacing:0){
            HStack {
                Button {dismiss()} label:{Image(systemName:"chevron.left").frame(width:44,height:44)}.accessibilityLabel("Back")
                Spacer()
                Text(clip.trial ? "Trial reel":"Reel").font(.system(size:17,weight:.bold))
                Spacer()
                Button{detail=ReelRef(clip.code)}label:{
                    Image(systemName:"chart.bar").frame(width:44,height:44)
                }.accessibilityLabel("View insights")
            }.padding(.horizontal,10)
            GeometryReader { geo in
                let w=min(geo.size.width,geo.size.height*9/16)
                ZStack {
                    if let bytes=clip.cover,let img=CoverPool.image(bytes){
                        Image(uiImage:img).resizable().scaledToFill().frame(width:w,height:w*16/9).clipped()
                    }
                    FeedMovie(post:PersonalPost(code:clip.code,image:nil,clip:clip,caption:clip.caption),
                        open:{expanded=true},visible:phase == .active && detail==nil && !expanded,muted:$muted)
                }.frame(width:w,height:w*16/9).clipped().frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            HStack(spacing:12){
                Text(Route.creator).font(.system(size:15,weight:.bold)).lineLimit(1)
                Spacer()
                Button{detail=ReelRef(clip.code)}label:{
                    Label("View insights",systemImage:"chart.bar").font(.system(size:14,weight:.semibold))
                        .padding(.horizontal,14).frame(height:38).background(.white.opacity(0.16),in:Capsule())
                }
            }.padding(.horizontal,16).padding(.vertical,10)
            if !clip.caption.isEmpty {
                Button{expanded=true}label:{Text(clip.caption).font(.subheadline).lineLimit(2).frame(maxWidth:.infinity,alignment:.leading)}
                    .padding(.horizontal,16).padding(.bottom,8)
            }
        }.background(Color.black.ignoresSafeArea()).foregroundStyle(.white).buttonStyle(.plain)
        .environment(\.layoutDirection,.leftToRight)
        .fullScreenCover(item:$detail){ref in ReelInsights(ref:ref)}
        .fullScreenCover(isPresented:$expanded){CreatorPost(clip:clip)}
    }
}
private struct CreatorPost:View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var browser:Browser
    let clip:CreatorClip
    init(clip:CreatorClip){
        self.clip=clip
        _browser=StateObject(wrappedValue:Browser(start:clip.url,secondary:true))
    }
    var body:some View {
        VStack(spacing:0){
            HStack {
                Button {dismiss()} label:{ Image(systemName:"chevron.left").frame(width:44,height:44) }.accessibilityLabel("Back")
                Spacer()
                Text(clip.trial ? "Trial reel":"Reel").font(.headline)
                Spacer()
                Button{browser.detail=ReelRef(clip.code)}label:{
                    Image(systemName:"chart.bar").frame(width:44,height:44)
                }.accessibilityLabel("View insights")
            }
            WebSurface(web:browser.web).overlay {
                if browser.firstLoad {LoadingLayout(kind:.reel).background(Color.black)}
                if browser.failure != nil {Button("Try again"){browser.load(clip.url)}.buttonStyle(.bordered)}
            }
        }.environment(\.layoutDirection,.leftToRight)
        .fullScreenCover(item:$browser.detail,onDismiss:{browser.web.setAllMediaPlaybackSuspended(false,completionHandler:nil)}){ref in
            ReelInsights(ref:ref).onAppear{browser.web.setAllMediaPlaybackSuspended(true,completionHandler:nil)}
        }
        .onDisappear{browser.web.setAllMediaPlaybackSuspended(true,completionHandler:nil)}
    }
}
private struct OpenOwnReel:View {
    let items:[CreatorClip]
    @StateObject private var source=ReelSource()
    @State private var address=""
    @State private var checking:ReelRef?
    @State private var problem=false
    @State private var play:CreatorClip?
    private var ref:ReelRef?{
        let raw=address.trimmingCharacters(in:.whitespacesAndNewlines)
        guard var parts=URLComponents(string:raw),let host=parts.host?.lowercased(),["instagram.com","www.instagram.com","m.instagram.com"].contains(host) else{return nil}
        parts.host="www.instagram.com"
        return ReelRef(url:parts.url)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Open your reel").font(.title3.bold())
            Text("Paste the Instagram link to one of your own reels, including a trial missing from the grid.").font(.subheadline).foregroundStyle(.secondary)
            TextField("https://www.instagram.com/reel/…",text:$address)
                .keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                .textFieldStyle(.roundedBorder).disabled(checking != nil)
                .onChange(of:address){_ in problem=false}
            if checking != nil {ProgressView("Checking your reel…")}
            else {
                Button("Open reel"){
                    guard let ref else{return}
                    problem=false
                    if let item=items.first(where:{$0.code==ref.code}){play=item}else{checking=ref}
                }.buttonStyle(.borderedProminent).tint(.blue).disabled(ref==nil)
            }
            if problem {Text("Instagram couldn’t verify this video and its insights for your profile.").font(.footnote).foregroundStyle(.secondary)}
            Spacer()
        }.padding(20)
        .background{if checking != nil {WebSurface(web:source.web).frame(width:1160,height:1170).opacity(0).allowsHitTesting(false).accessibilityHidden(true)}}
        .task(id:checking){
            guard let item=checking else{return}
            var verified=false
            await source.load(item){data in
                if source.ownedVideo && (data["views"] != nil || data["follows"] != nil || data["interactions"] != nil) {verified=true}
            }
            guard !Task.isCancelled else{return}
            if verified {
                play=CreatorClip(code:item.code,posted:0,caption:"",trial:false,sharedToFeed:nil,views:nil,likes:nil,comments:nil,cover:nil)
            }else{problem=true}
            checking=nil
        }.fullScreenCover(item:$play){clip in CreatorPlayer(clip:clip)}
    }
}

struct CreatorShelf:View {
    @ObservedObject private var counts=ReelCounts.shared
    @State private var byLink=false
    @Environment(\.dismiss) private var dismiss
    @State private var index:CreatorIndex?
    @State private var all=false
    @State private var importing=false
    @State private var invalid=false
    @State private var play:CreatorClip?
    private var entries:[CreatorClip]{(index?.items ?? []).filter{all || $0.inTrials}.sorted{$0.date>$1.date}}
    @State private var details=false
    @State private var studio=false
    @State private var relaySetup=false
    @State private var loaded=false
    private func tile(_ clip:CreatorClip,width:CGFloat)->some View {
        let height=width*16/9
        return Button{play=clip} label:{
            ZStack(alignment:.bottomLeading){
                Color.black
                if let data=clip.cover,let photo=CoverPool.image(data){
                    Image(uiImage:photo).resizable().scaledToFill().frame(width:width,height:height).clipped()
                } else {
                    Text(clip.caption).font(.caption).lineLimit(4).padding(10)
                        .frame(width:width,height:height,alignment:.center)
                }
                LinearGradient(colors:[.clear,.black.opacity(0.52)],startPoint:.top,endPoint:.bottom)
                    .frame(height:48)
                if !all && !clip.knownTrial {
                    Image(systemName:"questionmark.circle").font(.caption).shadow(radius:2)
                        .padding(8).frame(width:width,height:height,alignment:.topTrailing)
                        .accessibilityLabel("Trial status unconfirmed")
                }
                let n=counts.values[clip.code] ?? clip.views
                Group {
                    HStack(spacing:4){
                        Image(systemName:"eye").font(.system(size:11,weight:.semibold))
                        Text(n?.formatted() ?? "—").font(.system(size:12,weight:.semibold))
                    }.padding(.horizontal,8).padding(.bottom,9)
                }
            }.foregroundStyle(.white).frame(width:width,height:height).clipped()
        }.buttonStyle(TouchStyle())
            .accessibilityLabel(clip.caption+" "+clip.date.formatted())
            .accessibilityValue((counts.values[clip.code] ?? clip.views).map{String($0)+" views"} ?? "Views unavailable")
    }
    private var options:some View {
        ScrollView { VStack(spacing:18) {
            Text("Trial reels").font(.headline)
            if let index {
                Text("Imported "+Date(timeIntervalSince1970:index.updated).formatted(date:.abbreviated,time:.shortened))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if let index {
                if let newest=index.items.compactMap(\.observedDate).max(){
                    Text("Includes view counts captured "+newest.formatted(date:.abbreviated,time:.shortened)).font(.footnote).foregroundStyle(.secondary)
                }
                let confirmed=index.items.filter{$0.inTrials && $0.knownTrial}.count
                let inferred=index.items.filter{$0.inTrials && !$0.knownTrial}.count
                Text("\(confirmed) observed or requested trials · \(inferred) not shared to feed").font(.footnote.weight(.semibold))
            }
            Text("A question mark identifies off-feed reels whose trial status is unknown. A dash means no view count is available. Open insights to check for updates.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Open your reel by link"){
                details=false
                DispatchQueue.main.asyncAfter(deadline:.now()+0.35){byLink=true}
            }.foregroundStyle(.blue)
            Button(all ? "Show trial reels":"Show all my reels"){all.toggle();details=false}
                .frame(maxWidth:.infinity,minHeight:44).background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:12))
            Button("Connect Meta for publishing"){details=false;DispatchQueue.main.asyncAfter(deadline:.now()+0.4){relaySetup=true}}
            Button("Import from Trial Studio"){
                details=false
                DispatchQueue.main.asyncAfter(deadline:.now()+0.32){importing=true}
            }.font(.body.weight(.semibold)).foregroundStyle(.blue)
        }.padding(24) }.presentationDetents([.medium,.large]).presentationDragIndicator(.visible)
    }
    var body:some View {
        VStack(spacing:0) {
            HStack{
                Button{dismiss()} label:{
                    Image(systemName:"chevron.left").font(.system(size:20,weight:.medium))
                        .frame(width:44,height:44).modifier(DockGlass())
                }.accessibilityLabel("Back")
                Spacer()
                Text(all ? "My reels":"Trial reels").font(.system(size:16,weight:.bold))
                Spacer()
                Button{details=true} label:{
                    Image(systemName:"info.circle").font(.system(size:23,weight:.medium))
                        .frame(width:44,height:44).modifier(DockGlass())
                }.accessibilityLabel("Trial reels information and import")
            }.frame(height:54).padding(.horizontal,16).buttonStyle(TouchStyle(compact:true))
            .background(.ultraThinMaterial)
            GeometryReader{geo in
                let width=max(1,(geo.size.width-2)/3)
                ScrollView {
                    LazyVGrid(columns:Array(repeating:GridItem(.fixed(width),spacing:1),count:3),spacing:1){
                        ForEach(entries){item in tile(item,width:width)}
                    }.id(all)
                    if !loaded { ProgressView().padding(.top,36) }
                    if loaded && entries.isEmpty {
                        Text("No imported reels yet").font(.subheadline).foregroundStyle(.secondary).padding(.top,40)
                    }
                }.scrollIndicators(.hidden)
                .refreshable{CreatorCache.reset(); index=await CreatorCache.read()}
            }
            Button{studio=true} label:{
                Text("Create trial reel").font(.system(size:15,weight:.semibold))
                    .frame(maxWidth:.infinity,minHeight:44).foregroundStyle(.white)
                    .background(trialBlue,in:RoundedRectangle(cornerRadius:12,style:.continuous))
            }.buttonStyle(TouchStyle()).padding(.horizontal,16).padding(.vertical,12)
        }.environment(\.layoutDirection,.leftToRight).tint(.primary)
        .sheet(isPresented:$byLink){OpenOwnReel(items:index?.items ?? []).presentationDetents([.medium,.large]).presentationDragIndicator(.visible)}
        .sheet(isPresented:$details){options}
        .sheet(isPresented:$relaySetup){ReelConnection()}
        .fullScreenCover(isPresented:$studio){ReelStudio(trial:true)}
        .task{index=await CreatorCache.read();loaded=true}
        .fullScreenCover(item:$play){clip in CreatorPlayer(clip:clip)}
        .fileImporter(isPresented:$importing,allowedContentTypes:[.json]){result in
            do {
                let url=try result.get()
                let scoped=url.startAccessingSecurityScopedResource()
                defer{if scoped {url.stopAccessingSecurityScopedResource()}}
                guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max)<20_000_000 else{throw CocoaError(.fileReadTooLarge)}
                let bytes=try Data(contentsOf:url)
                let next=try CreatorIndex.verified(bytes)
                guard next.updated >= (index?.updated ?? 0), next.classified || index?.classified != true else{throw CocoaError(.fileReadCorruptFile)}
                try FileManager.default.createDirectory(at:CreatorIndex.local.deletingLastPathComponent(),withIntermediateDirectories:true)
                try bytes.write(to:CreatorIndex.local,options:[.atomic,.completeFileProtection])
                CreatorCache.reset()
                index=next
            }catch{invalid=true}
        }
        .alert("Choose a recent CreatorIndex.json for this profile.",isPresented:$invalid){Button("OK",role:.cancel){}}
    }
}

private struct MetaConnection:View {
    @StateObject private var page:ProfessionalPage
    @Environment(\.dismiss) private var dismiss
    init(url:URL){_page=StateObject(wrappedValue:ProfessionalPage(upload:nil,initial:url))}
    var body:some View {
        NavigationStack {
            VStack {
                Text("Sign in to Meta, select quietgram_example and Instagram, then tap Done.").font(.footnote).multilineTextAlignment(.center).padding(.horizontal)
                if let error=page.problem {Text(error).font(.footnote)}
                WebSurface(web:page.web)
            }.navigationTitle("Meta Business Suite").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("Done"){dismiss()}}}
        }
    }
}
