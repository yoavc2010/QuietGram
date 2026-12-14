import SwiftUI
import WebKit
import Charts
import CryptoKit

final class ReelSource:NSObject,ObservableObject,WKNavigationDelegate {
    let web:WKWebView
    var ref:ReelRef?
    private(set) var ownedVideo=false
    override init(){
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.allowsInlineMediaPlayback=true
        config.allowsPictureInPictureMediaPlayback=false
        config.allowsAirPlayForMediaPlayback=false
        config.userContentController.addUserScript(WKUserScript(source:"""
        document.addEventListener('play',e=>{if(e.target.tagName==='VIDEO'){e.target.muted=true;e.target.pause()}},true);
        """,injectionTime:.atDocumentStart,forMainFrameOnly:true))
        web=WKWebView(frame:CGRect(x:0,y:0,width:1160,height:1170),configuration:config)
        super.init();web.navigationDelegate=self
        web.setAllMediaPlaybackSuspended(true,completionHandler:nil)
    }
    func webView(_ view:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
        guard action.targetFrame?.isMainFrame==true,let url=action.request.url,let ref,
              ReelRef(url:url)==ref || ReelRef.report(url) else{decisionHandler(.cancel);return}
        decisionHandler(.allow)
    }
    @MainActor func load(_ item:ReelRef,receive:([String:String])->Void) async {
        ownedVideo=false;ref=item;web.load(URLRequest(url:Route.home.appendingPathComponent("p/"+item.code+"/").appending(queryItems:[URLQueryItem(name:"hl",value:"en")])))
        defer{if !Task.isCancelled{web.stopLoading()}}
        var last="",opened=false,hits=0
        for tick in 0..<51 {
            try? await Task.sleep(nanoseconds:tick<7 && hits==0 ? 130_000_000:410_000_000)
            guard !Task.isCancelled else{return}
            guard let result=try? await web.callAsyncJavaScript(ReelReader.read,arguments:["code":item.code,"opened":opened,"owner":Route.creator],in:nil,contentWorld:.defaultClient) as? [String:Any], !Task.isCancelled else{continue}
            if result["stage"] as? String=="opened"{opened=true;ownedVideo=result["ownedVideo"] as? Bool ?? false}
            let data=result["data"] as? [String:String] ?? [:]
            let fields=data.keys.sorted().map{$0+"="+(data[$0] ?? "")}.joined(separator:",")
            let state=(result["stage"] as? String ?? "")+" "+(result["shape"] as? String ?? "")+" "+fields
            if last != state {
                #if DEBUG
                print("QG report",data.keys.sorted())
                #endif
                last=state;hits=0
            }
            if !data.isEmpty {
                if hits==0{receive(data)}
                hits+=1
                if hits>=4 && (data["views"] != nil || hits>=9){return}
            }
        }
    }
}

@MainActor final class ReelCounts:ObservableObject {
    static let shared=ReelCounts()
    @Published private(set) var values=[String:Int]()
    private let file=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("ReelViews-"+Route.creator+".json")
    private init(){
        if let data=try? Data(contentsOf:file),let counts=try? JSONDecoder().decode([String:Int].self,from:data){values=counts}
    }
    func update(code:String,count:Int){
        guard values[code] != count else{return}
        values[code]=count
        try? FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try? JSONEncoder().encode(values).write(to:file,options:[.atomic,.completeFileProtection])
    }
}

struct ReelInsights:View {
    let ref:ReelRef
    var initial:CreatorClip?=nil
    @ObservedObject private var counts=ReelCounts.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduce
    @StateObject private var source=ReelSource()
    @State private var clip:CreatorClip?
    @State private var saved:Date?
    @State private var reading=true
    @State private var live=false
    @State private var fresh=[String:String]()
    @State private var history=[DashboardSample]()
    @State private var tab=0
    @State private var generation=0
    @State private var help=false
    @Namespace private var line
    private let pink=Color(red:0.96,green:0,blue:0.78)
    private let violet=Color(red:0.35,green:0.08,blue:0.98)
    private var muted:Color{scheme == .dark ? .init(white:0.69):Color(red:0.41,green:0.45,blue:0.49)}
    private var card:Color{scheme == .dark ? Color(white:0.12):Color(red:0.94,green:0.95,blue:0.96)}
    private let labels=["Overview","Engagement","Audience"]
    private let actions=[("likes","heart","Likes"),("comments","bubble","Comments"),("reposts","arrow.triangle.2.circlepath","Reposts"),("shares","paperplane","Shares"),("saves","bookmark","Saves")]
    private var data:[String:String]{
        var values=fresh
        if let clip {
            for (key,value) in clip.snapshot ?? [:] where values[key]==nil {values[key]=value}
            for (key,n) in [("views",counts.values[ref.code] ?? clip.views),("likes",clip.likes),("comments",clip.comments)] where values[key]==nil {
                if let n {values[key]=n.formatted()}
            }
        }
        return values
    }
    private var surface:Color{Color(uiColor:.systemBackground)}
    @MainActor private func read() async {
        reading=true;live=false
        let index=await CreatorCache.read()
        guard !Task.isCancelled else{return}
        clip=(initial?.code==ref.code ? initial:nil) ?? index?.items.first{$0.code==ref.code}
        saved=index.map{Date(timeIntervalSince1970:$0.updated)}
        let folder=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first?.appendingPathComponent("QuietReelMetrics")
        let key=SHA256.hash(data:Data((Route.creator+"/"+ref.code).utf8)).map{String(format:"%02x",$0)}.joined()
        if let folder {history=(try? DashboardSeries.save(owner:key,period:90,report:[:],directory:folder)) ?? []}
        await source.load(ref){incoming in
            fresh=incoming;live=true
            if let folder,let raw=incoming["views"],let count=DashboardSeries.count(raw),!raw.lowercased().contains(where:{$0.isLetter}){
                ReelCounts.shared.update(code:ref.code,count:count)
                history=(try? DashboardSeries.save(owner:key,period:90,report:["views":String(count)],directory:folder)) ?? history
                var path=folder,props=URLResourceValues();props.isExcludedFromBackup=true;try? path.setResourceValues(props)
            }
        }
        if !Task.isCancelled {reading=false}
    }
    private var header:some View {
        HStack {
            Button{dismiss()}label:{Image(systemName:"chevron.left").frame(width:44,height:44).modifier(DockGlass())}.accessibilityLabel("Back")
            Spacer();Text("Reel insights").font(.system(size:16,weight:.bold)).padding(.leading,38);Spacer()
            HStack(spacing:0){
                Button{generation+=1}label:{Image(systemName:"chart.line.uptrend.xyaxis").frame(width:41,height:44)}
                    .disabled(reading).accessibilityLabel("Refresh insights")
                Menu{
                    Button("Refresh insights"){generation+=1}.disabled(reading)
                    Button("Open original in Instagram"){UIApplication.shared.open(ref.url)}
                    ShareLink(item:ref.url){Label("Share link",systemImage:"paperplane")}
                    Button("About these insights"){help=true}
                }label:{Image(systemName:"ellipsis").frame(width:41,height:44)}.accessibilityLabel("More")
            }.modifier(DockGlass())
        }.font(.system(size:19,weight:.medium)).padding(.horizontal,16).frame(height:52)
    }
    private var cover:some View {
        VStack(spacing:22){
            ZStack{
                card
                if let bytes=clip?.cover,let photo=UIImage(data:bytes){
                    Image(uiImage:photo).resizable().scaledToFill()
                }else{Image(systemName:"play.rectangle").foregroundStyle(muted)}
            }.frame(width:126,height:225).clipShape(RoundedRectangle(cornerRadius:7))
            HStack(spacing:0){
                ForEach(actions,id:\.0){key,symbol,title in
                    VStack(spacing:7){
                        Image(systemName:symbol).font(.system(size:18,weight:.medium)).frame(height:21)
                        Text(data[key] ?? "—").font(.system(size:14,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    }.frame(maxWidth:.infinity).accessibilityElement(children:.ignore)
                    .accessibilityLabel(title+" "+(data[key] ?? "not reported"))
                }
            }.padding(.horizontal,24)
        }.padding(.top,20).padding(.bottom,11)
    }
    private var tabs:some View{
        HStack(spacing:0){
            ForEach(labels.indices,id:\.self){i in
                Button{tab=i}label:{
                    Text(labels[i]).font(.system(size:14,weight:.semibold)).foregroundStyle(tab==i ? Color.primary:muted)
                        .frame(maxWidth:.infinity).frame(height:44).contentShape(Rectangle())
                        .overlay(alignment:.bottom){
                            if i==tab{Rectangle().frame(width:98,height:2).matchedGeometryEffect(id:"bar",in:line)}
                        }
                }.accessibilityAddTraits(tab==i ? .isSelected:[])
            }
        }.background(surface).overlay(alignment:.bottom){Divider()}
    }
    private func title(_ text:String)->some View{
        Button{help=true}label:{HStack(spacing:8){Text(text).font(.system(size:16,weight:.bold));Image(systemName:"info.circle").font(.system(size:14,weight:.medium))}}
    }
    @ViewBuilder private func metric(_ key:String,_ text:String)->some View {
        if let n=data[key] {
            HStack{Text(text);Spacer();Text(n).fontWeight(.semibold)}.font(.system(size:16)).padding(.vertical,4)
        }
    }
    @ViewBuilder private func bar(_ key:String,_ label:String,_ color:Color)->some View{
        if let raw=data[key],let value=DashboardSeries.fraction(raw){
            VStack(alignment:.leading,spacing:4){
                Text(label).font(.system(size:14))
                HStack(spacing:10){
                    GeometryReader{g in Capsule().fill(card).overlay(alignment:.leading){Capsule().fill(color).frame(width:g.size.width*value)}}
                        .frame(height:8)
                    Text(raw).font(.system(size:14,weight:.semibold))
                }
            }
        }
    }
    @ViewBuilder private var impact:some View {
        let rows=[("skipRate","Skip rate","clock"),("shareRate","Share rate","paperplane"),("likeRate","Like rate","heart"),("saveRate","Save rate","bookmark")]
        if rows.contains(where:{data[$0.0] != nil}){
            VStack(alignment:.leading,spacing:10){
                title("What impacts your views")
                Text("Rates reported by Instagram").font(.caption).foregroundStyle(muted)
                ForEach(rows,id:\.0){key,label,icon in
                    if let value=data[key] {
                        HStack(spacing:12){
                            Image(systemName:icon).font(.system(size:18)).frame(width:43,height:43).background(card,in:Circle())
                            Text(label).font(.system(size:14,weight:.semibold))
                            Spacer()
                            Text(value).font(.system(size:16,weight:.bold))
                        }.frame(minHeight:54)
                    }
                }
            }.padding(.top,6)
        }
    }
    private var overview:some View {
        let choices=[("views","Views"),("viewers","Viewers"),("average","Average watch time"),("follows","Follows"),("reach","Accounts reached"),("time","Watch time"),("interactions","Interactions"),("active","Accounts engaged")]
        let regular=choices.filter{(clip?.knownTrial==true && ["views","viewers","average","follows"].contains($0.0)) || (fresh.isEmpty && reading) || data[$0.0] != nil}
        let extras=[("likes","Likes"),("comments","Comments"),("shares","Shares"),("saves","Saves")].filter{data[$0.0] != nil}
        let keys=regular.count<4 ? regular+Array(extras.prefix(4-regular.count)):regular
        return VStack(alignment:.leading,spacing:17){
            VStack(alignment:.leading,spacing:3){
                title("Summary")
                if clip?.knownTrial==true {Text("Trial reel").font(.caption).foregroundStyle(muted)}
                if let date=clip?.observedDate, fresh["views"] == nil || clip?.snapshot?.keys.contains(where:{fresh[$0]==nil}) == true {
                    Text("Includes figures captured "+date.formatted(date:.abbreviated,time:.shortened)).font(.caption2).foregroundStyle(muted)
                }
                if data["facebook"] != nil {Text("Crossposted to Facebook").font(.system(size:12)).foregroundStyle(muted)}
            }
            if !reading && data["views"]==nil {
                Label("Instagram hasn’t provided a view count for this reel.",systemImage:"info.circle")
                    .font(.subheadline).foregroundStyle(muted)
            }
            LazyVGrid(columns:[GridItem(.flexible(),spacing:12),GridItem(.flexible())],spacing:12){
                ForEach(Array(keys.prefix(4)),id:\.0){key,label in
                    VStack(alignment:.leading,spacing:8){
                        Text(label).font(.system(size:12,weight:.semibold)).foregroundStyle(muted)
                        Text(data[key] ?? "—").font(.system(size:20,weight:.bold)).redacted(reason:reading && data[key]==nil ? .placeholder:[])
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,16).frame(height:80).background(card,in:RoundedRectangle(cornerRadius:12))
                }
            }
            impact
            ForEach(Array(keys.dropFirst(4)),id:\.0){key,label in metric(key,label)}
            if history.count>1 {
                title("Views over time").padding(.top,6)
                    Chart(history,id:\.day){item in
                        if let n=item.counts["views"]{
                            LineMark(x:.value("Date",item.day),y:.value("Views",n)).foregroundStyle(pink).lineStyle(StrokeStyle(lineWidth:3))
                            PointMark(x:.value("Date",item.day),y:.value("Views",n)).foregroundStyle(pink)
                        }
                    }.chartYAxis{AxisMarks(position:.leading)}.frame(height:155)
                Text("Measured when you open this reel’s insights.").font(.caption).foregroundStyle(muted)
            }
            metric("instagram","Instagram views");metric("facebook","Facebook views")
            if history.count==1 {
                Text("The views chart starts after readings on two different days.").font(.caption).foregroundStyle(muted)
            }
        }
    }
    private var engagement:some View {
        VStack(alignment:.leading,spacing:12){
            if data["visits"] != nil || data["follows"] != nil{
                title("Actions after viewing");metric("visits","Profile visits");metric("follows","Follows")
            }
            title("Interactions").padding(.top,4)
            ForEach(actions,id:\.0){key,_,label in metric(key,label)}
            metric("active","Accounts engaged")
        }
    }
    private var audience:some View {
        VStack(alignment:.leading,spacing:12){
            title("Who viewed your reel")
            bar("followers","Followers",pink);bar("others","Non-followers",violet)
            metric("reach","Accounts reached");metric("viewers","Viewers")
            if data["followers"]==nil && data["others"]==nil && !reading {Text("Instagram hasn’t provided the follower split for this reel.").foregroundStyle(muted).font(.subheadline)}
            if data["women"] != nil || data["men"] != nil {
                title("Gender");bar("women","Women",pink);bar("men","Men",violet)
            }
            let ages=["13-17","18-24","25-34","35-44","45-54","55-64","65+"]
            if ages.contains(where:{data[$0] != nil}){
                title("Age range");ForEach(ages,id:\.self){age in bar(age,age,pink)}
            }
        }
    }
    var body:some View{
        VStack(spacing:0){
            header
            ScrollViewReader{scroll in
                ScrollView{
                    LazyVStack(spacing:0,pinnedViews:.sectionHeaders){
                        cover.id("top")
                        Section {
                            VStack(alignment:.leading,spacing:16){
                                if tab==0{overview}else if tab==1{engagement}else{audience}
                                if reading {ProgressView().frame(maxWidth:.infinity)}
                                else if !live{
                                    Text(clip != nil ? "Live report unavailable. Showing imported figures.":"No report available for this reel.").foregroundStyle(muted).font(.footnote)
                                    Button("Try again"){generation+=1}.foregroundStyle(.blue)
                                }
                                if let saved,clip != nil,fresh["likes"]==nil || fresh["comments"]==nil {Text("Imported "+saved.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(muted)}
                            }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,16).padding(.vertical,24)
                        }header:{tabs}
                    }
                }.refreshable{generation+=1}
                .onChange(of:tab){_ in withAnimation(reduce ? nil:.easeOut(duration:0.2)){scroll.scrollTo("top",anchor:.top)}}
            }
        }.buttonStyle(.plain).environment(\.layoutDirection,.leftToRight)
        .background{if reading {WebSurface(web:source.web).frame(width:1160,height:1170).opacity(0).allowsHitTesting(false).accessibilityHidden(true)}}
        .task(id:generation){await read()}
        .modifier(ForegroundRefresh(interval:180,enabled:!reading && !help){generation+=1})
        .alert("About these insights",isPresented:$help){Button("OK",role:.cancel){}}message:{Text("Each report belongs to one reel. Dashes indicate missing metrics. Likes and comments can come from your last import.")}
    }
}
