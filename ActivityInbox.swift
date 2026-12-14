import SwiftUI
import WebKit
import Combine

struct ActivityInbox:View {
    let route:ActivityRoute
    @StateObject private var page:Browser
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var tab=0
    @State private var status="loading"
    @State private var generation=0
    @State private var current:URL?
    @State private var info=false
    init(route:ActivityRoute){
        self.route=route
        _page=StateObject(wrappedValue:Browser(start:route.url,secondary:true))
    }
    private var listing:Bool{current==nil || ActivityRoute.accepts(current)}
    private func back(){
        if listing{dismiss()}
        else if page.web.canGoBack {page.web.goBack()}
        else{page.load(route.url)}
    }
    private var header:some View {
        HStack(spacing:14){
            Button(action:back){
                Image(systemName:"chevron.left").font(.system(size:20,weight:.medium)).frame(width:44,height:44).modifier(DockGlass())
            }.accessibilityLabel("Back")
            Text(listing ? (route.account ?? "Notifications"):"Instagram")
                .font(.system(size:listing ? 22:17,weight:.bold)).lineLimit(1).minimumScaleFactor(0.68)
            Spacer()
            Button{info=true}label:{
                Image(systemName:"bell.badge").font(.system(size:21)).frame(width:44,height:44)
            }.accessibilityLabel("Notification options")
        }.padding(.leading,16).padding(.trailing,6).frame(height:55)
    }
    private var filters:some View {
        ScrollViewReader {proxy in
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:8){
                    ForEach(ActivityFilter.names.indices,id:\.self){i in
                        Button{
                            guard i != tab else{return}
                            UISelectionFeedbackGenerator().selectionChanged()
                            status="loading";tab=i
                            withAnimation(reduce ? nil:.easeOut(duration:0.18)){proxy.scrollTo(i,anchor:.center)}
                        }label:{
                            Text(ActivityFilter.names[i]).font(.system(size:12,weight:.semibold))
                                .padding(.horizontal,13).frame(height:33)
                                .foregroundStyle(tab==i ? Color.indigo:Color.primary)
                                .background(tab==i ? Color.blue.opacity(0.11):Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:8))
                                .frame(height:44).contentShape(Rectangle())
                        }.id(i).accessibilityAddTraits(tab==i ? .isSelected:[])
                    }
                }.padding(.horizontal,16)
            }
        }.frame(height:48)
    }
    private var placeholder:some View {
        VStack(spacing:18){
            ForEach(0..<10,id:\.self){i in
                HStack(spacing:14){
                    Circle().frame(width:54,height:54)
                    VStack(alignment:.leading,spacing:8){
                        Capsule().frame(height:11)
                        Capsule().frame(width:i%2==0 ? 130:175,height:11)
                    }
                }
            }
            Spacer(minLength:0)
        }.foregroundStyle(Color(uiColor:.tertiarySystemFill)).padding(16)
        .accessibilityElement(children:.ignore).accessibilityLabel("Loading notifications")
        .allowsHitTesting(false)
    }
    @MainActor private func render()async {
        guard listing else{return}
        let chosen=tab
        status="loading"
        page.web.scrollView.setContentOffset(.zero,animated:false)
        for step in 0..<40{
            guard !Task.isCancelled,listing else{return}
            if !page.web.isLoading || step>=6 {
                let result=try? await page.web.callAsyncJavaScript(ActivityFilter.style,arguments:["tab":chosen],in:nil,contentWorld:.defaultClient) as? String
                guard !Task.isCancelled,listing,chosen==tab else{return}
                if let result,["ready","empty"].contains(result){
                    status=result
                    #if DEBUG
                    print("QuietGram activity layout",result)
                    #endif
                    return
                }
                if result=="fallback" && step>12 {break}
            }
            try? await Task.sleep(nanoseconds:240_000_000)
        }
        if !Task.isCancelled {status="fallback"}
    }
    private func refresh(){page.refresh();generation+=1}
    var body:some View{
        VStack(spacing:0){
            header
            if listing{filters}
            ZStack {
                WebSurface(web:page.web)
                    .allowsHitTesting(!listing || status=="ready" || (status=="fallback" && tab==0))
                    .accessibilityHidden(listing && status != "ready" && !(status=="fallback" && tab==0))
                if let problem=page.failure {
                    VStack(spacing:18){Text(problem);Button("Try again"){refresh()}.foregroundStyle(.blue)}
                        .frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(uiColor:.systemBackground))
                }else if listing && status=="loading"{
                    GeometryReader{_ in placeholder}.clipped().background(Color(uiColor:.systemBackground))
                }else if listing && (status=="empty" || (status=="fallback" && tab != 0)){
                    VStack(spacing:12){
                        Image(systemName:"heart.text.square").font(.system(size:42,weight:.light)).frame(width:84,height:84).overlay(Circle().stroke(lineWidth:1))
                        Text(status=="fallback" ? "Filter unavailable":tab==1 ? "No confirmed matches":"Nothing to see here yet").font(.title3.bold())
                        Text(status=="fallback" ? "Instagram didn’t provide separate notifications to filter.":tab==1 ? "Only notifications marked Following by Instagram can be included.":"No matches in the notifications loaded from Instagram.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button("View all"){tab=0}.foregroundStyle(.blue).frame(height:44)
                    }.padding(22).frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(uiColor:.systemBackground))
                }
            }
        }.environment(\.layoutDirection,.leftToRight).buttonStyle(.plain)
        .task(id:"\(tab)-\(generation)-\(listing)"){await render()}
        .modifier(ForegroundRefresh(interval:120,enabled:listing && !info && status != "loading"){
            if page.web.scrollView.contentOffset.y<5 && !page.web.scrollView.isDragging {refresh()}
        })
        .onReceive(page.web.publisher(for:\.url)){url in
            if let url{current=url}
        }
        .onReceive(page.web.scrollView.publisher(for:\.contentSize).removeDuplicates().debounce(for:.milliseconds(200),scheduler:RunLoop.main)){_ in
            guard listing,tab != 0,status=="ready" || status=="empty" else{return}
            let chosen=tab
            Task{@MainActor in
                let raw=try? await page.web.callAsyncJavaScript(ActivityFilter.style,arguments:["tab":chosen],in:nil,contentWorld:.defaultClient)
                if let value=raw as? String,listing,tab==chosen,
                   status != "loading",value=="empty" || value=="ready"{status=value}
            }
        }
        .confirmationDialog("Notifications",isPresented:$info){
            Button("Refresh notifications"){if !listing{page.load(route.url)}else{refresh()}}
            Button("Cancel",role:.cancel){}
        }message:{Text("Filters apply to the notifications loaded from Instagram.")}
        .fullScreenCover(item:$page.detail){ref in ReelInsights(ref:ref)}
    }
}


private struct SettingsLink:Identifiable {
    let name:String
    let icon:String
    let url:URL
    var id:String{url.absoluteString}
    static let root=Route.home.appendingPathComponent("accounts/edit",isDirectory:true)
    static func from(_ row:[String])->Self?{
        guard row.count==2,let url=URL(string:row[1]),Route(url) == .page,!Route.isSignIn(url),
              url.host=="www.instagram.com",url.query==nil,url.fragment==nil,
              ["/accounts/","/settings/","/your_activity/","/archive/","/privacy/"].contains(where:url.path.hasPrefix),
              !url.path.contains("logout"),!url.path.contains("remove"),!url.path.contains("delete"),
              !row[0].isEmpty,row[0].count<65 else{return nil}
        let icons=[("notification","bell"),("privacy","lock"),("message","paperplane"),("account","person.circle"),("blocked","nosign"),("time","clock"),("profile","person.crop.circle"),("comment","bubble.left"),("activity","clock.arrow.circlepath"),("archive","archivebox"),("language","globe"),("accessibility","accessibility")]
        let icon=icons.first{row[0].lowercased().contains($0.0)}?.1 ?? "gearshape"
        return Self(name:row[0],icon:icon,url:url)
    }
    static let collect = #"""
    if(location.hostname!=='www.instagram.com'||!location.pathname.startsWith('/accounts/'))return [];
    return [...document.querySelectorAll('a[href]')].filter(a=>a.origin===location.origin&&!a.closest('footer,article')&&a.getClientRects().length>0)
      .map(a=>[(a.innerText||a.getAttribute('aria-label')||'').trim().split('\n')[0],a.href]).slice(0,100);
    """#
}

struct SettingsHub:View{
    let browser:Browser
    @Environment(\.dismiss) private var dismiss
    @State private var filter=""
    @State private var links=[SettingsLink]()
    @State private var target:SettingsLink?
    @State private var connect=false
    @State private var dashboard=false
    @State private var loading=true
    @StateObject private var source=Browser(start:SettingsLink.root,secondary:true)
    private func match(_ text:String)->Bool{
        let key=filter.trimmingCharacters(in:.whitespacesAndNewlines)
        return key.isEmpty || text.localizedCaseInsensitiveContains(key)
    }
    private func heading(_ name:String)->some View{
        Text(name).font(.system(size:14,weight:.semibold)).foregroundStyle(.secondary)
            .padding(.top,16).padding(.bottom,9).padding(.horizontal,16)
    }
    private func entry(_ name:String,_ icon:String,detail:String="",action:@escaping ()->Void)->some View{
        Button(action:action){
            HStack(spacing:12){
                Image(systemName:icon).font(.system(size:21,weight:.regular)).frame(width:25)
                VStack(alignment:.leading,spacing:2){
                    Text(name).font(.system(size:16))
                    if !detail.isEmpty{Text(detail).font(.system(size:14)).foregroundStyle(.secondary)}
                }
                Spacer()
                Image(systemName:"chevron.right").font(.system(size:14,weight:.semibold)).foregroundStyle(.secondary)
            }.multilineTextAlignment(.leading).padding(.horizontal,16).padding(.vertical,5).frame(minHeight:48).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    @MainActor private func discover()async{
        defer{loading=false}
        for _ in 0..<18{
            do{try await Task.sleep(nanoseconds:350_000_000)}catch{return}
            if let rows=try? await source.web.callAsyncJavaScript(SettingsLink.collect,arguments:[:],in:nil,contentWorld:.defaultClient) as? [[String]]{
                var found=Set<String>()
                let items=rows.compactMap(SettingsLink.from).filter{found.insert($0.id).inserted && $0.url.path != SettingsLink.root.path}
                if !items.isEmpty{links=items;if items.count>4{return}}
            }
        }
    }
    var body:some View{
        VStack(spacing:0){
            HStack{
                Button{dismiss()}label:{Image(systemName:"chevron.left").font(.system(size:20)).frame(width:44,height:44)}.accessibilityLabel("Back")
                Spacer();Text("Settings and activity").font(.system(size:17,weight:.bold));Spacer();Color.clear.frame(width:44)
            }.frame(height:48)
            HStack{
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("Search",text:$filter).autocorrectionDisabled().textInputAutocapitalization(.never)
                if !filter.isEmpty{Button{filter=""}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)}}
            }.padding(.horizontal,14).frame(height:44).background(Color(uiColor:.secondarySystemBackground),in:Capsule()).padding(.horizontal,16).padding(.bottom,8)
            ScrollView{
                LazyVStack(alignment:.leading,spacing:0){
                    let edit=match("Edit profile Instagram settings עריכת פרופיל הגדרות")
                    let meta=match("Meta connection הרשאות מטא")
                    let saved=match("Saved שמורים")
                    let insights=match("Your dashboard insights נתונים")
                    let available=links.filter{match($0.name)}
                    if edit || meta{
                        heading("Your account")
                        if edit{entry("Edit profile","person.crop.circle",detail:"Instagram settings"){target=SettingsLink(name:"Edit profile",icon:"person",url:SettingsLink.root)}}
                        if meta{entry("Meta connection","link",detail:"QuietGram · Publishing and insights"){connect=true}}
                        Color(uiColor:.secondarySystemBackground).frame(height:6).padding(.top,10)
                    }
                    if saved || !available.isEmpty{
                        heading("How you use Instagram")
                        if saved{entry("Saved","bookmark"){target=SettingsLink(name:"Saved",icon:"bookmark",url:Route.home.appendingPathComponent(Route.creator+"/saved",isDirectory:true))}}
                        ForEach(available){item in entry(item.name,item.icon){target=item}}
                        Color(uiColor:.secondarySystemBackground).frame(height:6).padding(.top,10)
                    }
                    if insights{heading("Your insights and tools");entry("Your dashboard","chart.bar"){dashboard=true}}
                    if loading{ProgressView().frame(maxWidth:.infinity).padding()}
                    if !edit && !meta && !saved && !insights && available.isEmpty && !loading{Text("No matching settings").foregroundStyle(.secondary).padding(16)}
                    entry("All Instagram settings","gearshape"){target=SettingsLink(name:"Instagram settings",icon:"gearshape",url:SettingsLink.root)}
                }
            }.scrollDismissesKeyboard(.interactively)
        }.environment(\.layoutDirection,.leftToRight).foregroundStyle(.primary).tint(.primary)
        .background(Color(uiColor:.systemBackground))
        .background{WebSurface(web:source.web).frame(width:1120,height:1150).opacity(0.001).allowsHitTesting(false).accessibilityHidden(true)}
        .task{await discover()}
        .sheet(isPresented:$connect){ReelConnection()}
        .fullScreenCover(isPresented:$dashboard){QuietInsightsView(source:browser.web)}
        .fullScreenCover(item:$target){item in SettingsDestination(link:item)}
    }
}
private struct SettingsDestination:View{
    let link:SettingsLink
    @Environment(\.dismiss) private var dismiss
    @StateObject private var page:Browser
    init(link:SettingsLink){self.link=link;_page=StateObject(wrappedValue:Browser(start:link.url,secondary:true))}
    var body:some View{
        VStack(spacing:0){
            HStack{
                Button{if page.web.canGoBack{page.web.goBack()}else{dismiss()}}label:{Image(systemName:"chevron.left").frame(width:44,height:44)}
                Spacer();Text(link.name).font(.headline).lineLimit(1);Spacer();Button("Done"){dismiss()}.frame(minHeight:44)
            }.padding(.horizontal,12)
            WebSurface(web:page.web).overlay{if page.failure != nil{Button("Try again"){page.load(link.url)}.buttonStyle(.borderedProminent)}}
        }.tint(.blue).onDisappear{page.web.stopLoading();page.web.pauseAllMediaPlayback()}
    }
}
