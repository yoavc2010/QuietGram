import SwiftUI
import WebKit
import AVFoundation
import Photos
import Combine

enum StoryAction:String,Identifiable {
    case delete="Delete story",highlight="Highlight",save="Save…",post="Share as post…"
    case label="Edit AI Label",boost="Boost story",settings="Story settings",comments="Turn off commenting"
    case whatsapp="WhatsApp",facebook="Facebook",comment="Say something…",send="Send",mention="Mention",activity="Activity"
    var id:String{rawValue}
    var icon:String{
        switch self{
        case .delete:return "trash"
        case .highlight:return "heart.circle"
        case .save:return "arrow.down.to.line"
        case .post:return "square.grid.3x3"
        case .label:return "pencil.and.sparkles"
        case .boost:return "arrow.up.forward"
        case .settings:return "gearshape"
        case .comments:return "bubble.left.and.exclamationmark.bubble.right"
        case .whatsapp:return "phone.bubble"
        case .facebook:return "f.circle.fill"
        case .comment:return "bubble.left"
        case .send:return "paperplane"
        case .mention:return "at"
        case .activity:return "person.2"
        }
    }
}
enum StoryPopup {case share,more}
enum StoryPanelKind:Identifiable {
    case activity,send,mention,highlight,tools(StoryAction),social(StoryAction),post(ReelDelivery.StoryFrame)
    var id:String{
        switch self{
        case .activity:return "activity"
        case .send:return "send"
        case .mention:return "mention"
        case .highlight:return "highlight"
        case .tools(let a):return "tools"+a.rawValue
        case .social(let a):return "social"+a.rawValue
        case .post(let item):return "post"+item.id
        }
    }
}

private struct StoryAvatar:View{
    let user:AccountHit
    let size:CGFloat
    var body:some View{
        AsyncImage(url:user.picture){state in
            if let img=state.image{img.resizable().scaledToFill()}
            else{Image(systemName:"person.crop.circle.fill").resizable().foregroundStyle(.gray.opacity(0.5))}
        }.frame(width:size,height:size).clipShape(Circle())
    }
}
struct StoryFooter:View {
    let faces:[AccountHit]
    let activity:()->Void
    let share:()->Void
    let mention:()->Void
    let send:()->Void
    let more:()->Void
    private func item(_ name:String,_ icon:String,_ run:@escaping ()->Void)->some View{
        Button(action:run){
            VStack(spacing:7){
                Group{
                    if name=="Activity" && !faces.isEmpty {
                        HStack(spacing:-6){
                            ForEach(faces.prefix(3)){u in StoryAvatar(user:u,size:26).overlay(Circle().stroke(.black,lineWidth:1))}
                        }
                    }else if name=="Share on…" {
                        HStack(spacing:-2){Image(systemName:"phone.bubble");Image(systemName:"f.circle")}
                    }else{Image(systemName:icon)}
                }.font(.system(size:22,weight:.regular)).frame(height:26)
                Text(name).font(.system(size:11,weight:.medium)).lineLimit(1).minimumScaleFactor(0.85)
            }.frame(maxWidth:.infinity,minHeight:58).contentShape(Rectangle())
        }.accessibilityLabel(name)
    }
    var body:some View{
        HStack(spacing:0){
            item("Activity","person.2",activity).frame(maxWidth:.infinity)
            item("Share on…","square.and.arrow.up",share)
            item("Mention","at",mention).frame(width:65)
            item("Send","paperplane",send).frame(width:60)
            item("More","ellipsis",more).frame(width:58)
        }.padding(.horizontal,9).frame(height:72).buttonStyle(.plain).foregroundStyle(.white)
    }
}
struct StoryFloatingMenu:View{
    let kind:StoryPopup
    let choose:(StoryAction)->Void
    let close:()->Void
    private var rows:[StoryAction]{
        kind == .more ? [.delete,.highlight,.save,.post,.label,.boost,.settings,.comments]:[.facebook,.whatsapp]
    }
    var body:some View{
        GeometryReader{g in
            let width:CGFloat=kind == .more ? 228:156
            let h=min(55,max(40,(g.size.height-120)/CGFloat(rows.count)))
            let center=kind == .more ? g.size.width-width/2-40 : min(g.size.width-width/2-8,max(width/2+8,g.size.width*0.38))
            ZStack(alignment:.topLeading){
                Color.black.opacity(0.001).contentShape(Rectangle()).ignoresSafeArea().onTapGesture(perform:close)
                VStack(spacing:0){
                    ForEach(rows){a in
                        Button{
                            UISelectionFeedbackGenerator().selectionChanged()
                            choose(a)
                        }label:{
                            HStack(spacing:13){
                                Image(systemName:a.icon).font(.system(size:20)).frame(width:25)
                                Text(a.rawValue).font(.system(size:16)).lineLimit(1).minimumScaleFactor(0.88)
                                Spacer(minLength:0)
                            }.padding(.horizontal,17).frame(width:width,height:h).contentShape(Rectangle())
                        }.foregroundStyle(a == .delete ? Color.red:Color.black)
                    }
                }.buttonStyle(.plain).background(.regularMaterial,in:RoundedRectangle(cornerRadius:20,style:.continuous))
                    .environment(\.colorScheme,.light)
                    .overlay(RoundedRectangle(cornerRadius:20).stroke(.white.opacity(0.25),lineWidth:0.7))
                    .shadow(color:.black.opacity(0.24),radius:16,y:4)
                    .position(x:center,y:g.size.height-74-h*CGFloat(rows.count)/2)
            }
        }.accessibilityAction(.escape,close)
    }
}

enum StoryLocalFile {
    static func download(_ item:ReelDelivery.StoryFrame)async throws->URL{
        guard PersonalSurface.media(item.url.absoluteString) != nil else{throw URLError(.badURL)}
        let session=ReelTransport.session()
        defer{session.finishTasksAndInvalidate()}
        let (temp,response)=try await session.download(from:item.url)
        defer{try? FileManager.default.removeItem(at:temp)}
        guard let http=response as? HTTPURLResponse,http.statusCode==200,
              let mime=http.mimeType, mime.hasPrefix(item.video ? "video/":"image/") || mime=="application/octet-stream"
        else{throw URLError(.badServerResponse)}
        try Task.checkCancellation()
        let dest=StoryVideo.output(item.video ? "mp4":(mime=="image/png" ? "png":"jpg"))
        try FileManager.default.moveItem(at:temp,to:dest)
        return dest
    }
    static func save(_ item:ReelDelivery.StoryFrame)async throws{
        let access=await PHPhotoLibrary.requestAuthorization(for:.addOnly)
        guard access == .limited || access == .authorized else{throw URLError(.noPermissionsToReadFile)}
        let file=try await download(item)
        defer{try? FileManager.default.removeItem(at:file)}
        try await PHPhotoLibrary.shared().performChanges{
            let change=PHAssetCreationRequest.forAsset()
            change.addResource(with:item.video ? .video:.photo,fileURL:file,options:nil)
        }
    }
}
private struct StoryPostReview:View {
    let frame:ReelDelivery.StoryFrame
    @State private var file:URL?
    @State private var failed=false
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        Group{
            if let file {ProfessionalView(upload:file,post:true)}
            else {VStack(spacing:18){
                if failed {Text("Couldn’t prepare this story.")}else{ProgressView("Preparing post…")}
                Button("Close"){dismiss()}
            }}
        }.task{
            do{
                let url=try await StoryLocalFile.download(frame)
                if Task.isCancelled{try? FileManager.default.removeItem(at:url)}else{file=url}
            }catch{failed=true}
        }.onDisappear{if let file{try? FileManager.default.removeItem(at:file)}}
    }
}

struct StoryWebFallback:View{
    let story:ProfileStory
    @Binding var link:URL?
    let paused:Bool
    let close:()->Void
    @StateObject private var page:Browser
    init(story:ProfileStory,link:Binding<URL?>,paused:Bool,close:@escaping ()->Void){
        self.story=story;_link=link;self.paused=paused;self.close=close
        _page=StateObject(wrappedValue:Browser(start:link.wrappedValue ?? story.url,secondary:true))
    }
    var body:some View {
        WebSurface(web:page.web)
            .overlay(alignment:.topTrailing){
                Button(action:close){Image(systemName:"xmark").font(.system(size:22,weight:.light)).shadow(radius:3).frame(width:44,height:44).background(.black.opacity(0.24),in:Circle())}.padding(5)
            }
            .overlay{if page.failure != nil{Button("Try again"){page.load(link ?? story.url)}.buttonStyle(.borderedProminent)}}
            .onChange(of:paused){page.web.setAllMediaPlaybackSuspended($0,completionHandler:nil)}
            .onReceive(page.web.publisher(for:\.url).compactMap{$0}.receive(on:RunLoop.main)){url in
                guard url.scheme=="https" else{return}
                if story.contains(url) {link=story.canonicalStory(url.absoluteString)}else{close()}
            }.onDisappear{page.web.stopLoading();page.web.setAllMediaPlaybackSuspended(true,completionHandler:nil)}
    }
}
private struct StoryShare: UIViewControllerRepresentable{
    let link:URL
    func makeUIViewController(context:Context)->UIActivityViewController{UIActivityViewController(activityItems:[link],applicationActivities:nil)}
    func updateUIViewController(_ controller:UIActivityViewController,context:Context){}
}

struct StoryPresentation:View {
    let kind:StoryPanelKind
    let story:ProfileStory
    let frames:[ReelDelivery.StoryFrame]
    let index:Int
    let link:URL
    let faces:[AccountHit]
    let select:(Int)->Void
    let viewers:(Int,[AccountHit])->Void
    @ViewBuilder var body:some View{
        switch kind{
        case .activity:
            StoryActivityPanel(story:story,frames:frames,initial:index,link:link,select:select,viewers:viewers)
                .preferredColorScheme(.light).presentationDetents([.large]).presentationDragIndicator(.hidden)
        case .mention,.send:
            StoryPeoplePanel(story:story,link:link,faces:faces,mention:kind.id=="mention")
                .preferredColorScheme(.light).presentationDragIndicator(.visible)
                .presentationDetents([.fraction(kind.id=="mention" ? 0.74:0.63),.large])
        case .highlight:HighlightEditor(finished:{})
        case .post(let frame):StoryPostReview(frame:frame)
        case .tools(let action):StoryControlPage(link:link,action:action)
        case .social(let action):StorySocial(link:link,action:action).presentationDetents([.medium])
        }
    }
}

private struct StorySocial:View{
    let link:URL
    let action:StoryAction
    @Environment(\.openURL) private var open
    @Environment(\.dismiss) private var dismiss
    @State private var share=false
    var body:some View{
        VStack(spacing:18){
            Image(systemName:action.icon).font(.system(size:37)).foregroundStyle(action == .facebook ? Color.blue:Color.green)
            Text(action.rawValue).font(.title3.bold())
            Text(link.absoluteString).lineLimit(2).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Continue to "+action.rawValue){
                if let url=StoryLinks.share(link,facebook:action == .facebook){
                    open(url){accepted in if !accepted{share=true}}
                }
            }.buttonStyle(.borderedProminent)
            Button("Share to…"){share=true}
            Button("Cancel"){dismiss()}.foregroundStyle(.secondary)
        }.padding().tint(.blue).preferredColorScheme(.light).sheet(isPresented:$share){StoryShare(link:link)}
    }
}

// Only navigation controls can be opened by the app. The user performs every
// mention, share, account edit and deletion in Instagram's own interface.
private struct StoryControlPage:View{
    let link:URL
    let action:StoryAction
    let recipient:String?
    @Environment(\.dismiss) private var dismiss
    @StateObject private var page:Browser
    @State private var copied=false
    init(link:URL,action:StoryAction,recipient:String?=nil){
        self.link=link;self.action=action;self.recipient=recipient
        _page=StateObject(wrappedValue:Browser(start:link,secondary:true))
    }
    private var guide:String{
        if let recipient {
            return action == .mention ? "אם מופיע Mention, בחר את @"+recipient+" ואשר באינסטגרם." : "בחר את @"+recipient+" בחלון השיתוף ואשר את השליחה באינסטגרם."
        }
        switch action {
        case .activity:return "פתח את רשימת הצופים בסטורי כדי לראות את הפעילות שאינסטגרם מציגה."
        case .send:return "בחר את הנמען ואשר את השליחה באינסטגרם."
        case .comment:return "אם התגובות מופעלות, אפשר לכתוב תגובה בסטורי."
        default:return "אם הפעולה זמינה בתפריט הסטורי, בחר אותה שם. שום שינוי לא בוצע."
        }
    }
    var body:some View{
        VStack(spacing:0){
            HStack{
                Button("Done"){dismiss()}.frame(minHeight:44)
                Spacer();Text(action.rawValue).font(.headline);Spacer()
                Button{page.load(link)}label:{Image(systemName:"arrow.clockwise").frame(width:44,height:44)}
            }.padding(.horizontal,14)
            Text(guide).font(.footnote).multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true).padding(.horizontal).padding(.bottom,8)
            if let recipient {
                Button(copied ? "Copied @"+recipient:"Copy @"+recipient){
                    UIPasteboard.general.string=recipient;copied=true
                }.font(.footnote.bold()).padding(.bottom,8)
            }
            WebSurface(web:page.web).overlay{if page.failure != nil{Button("Retry"){page.load(link)}.buttonStyle(.borderedProminent)}}
        }.tint(.blue).preferredColorScheme(.dark)
        .task{
            guard action == .activity,let expected=ProfileStory(Route.creator)?.canonicalStory(link.absoluteString) else{return}
            for _ in 0..<18{
                do{try await Task.sleep(nanoseconds:300_000_000)}catch{return}
                guard page.web.url?.path==expected.path else{continue}
                let result=try? await page.web.callAsyncJavaScript(StoryViewerRow.readList,arguments:["expected":expected.path,"mayOpen":true],in:nil,contentWorld:.defaultClient)
                if let data=result as? [String:Any],data["opened"] as? Bool==true || data["rows"] != nil{return}
            }
        }
        .onDisappear{page.web.stopLoading();page.web.setAllMediaPlaybackSuspended(true,completionHandler:nil)}
        .onReceive(page.web.publisher(for:\.url).compactMap{$0}){url in
            guard url.scheme=="https" else{return}
            if let owner=ProfileStory(Route.creator),owner.contains(link),!owner.contains(url) && !url.path.hasPrefix("/direct/") && !url.path.hasPrefix("/accounts/") {
                page.web.stopLoading();dismiss()
            }
        }
    }
}

private struct StoryPeoplePanel:View {
    let story:ProfileStory
    let link:URL
    let faces:[AccountHit]
    let mention:Bool
    @Environment(\.dismiss) private var dismiss
    @StateObject private var directory=AccountDirectory()
    @State private var term=""
    @State private var results=[AccountHit]()
    @State private var recent=[AccountHit]()
    @State private var chosen:AccountHit?
    @State private var busy=false
    @State private var copied=false
    @State private var shareSystem=false
    @State private var social:StoryAction?
    @State private var continueToStory=false
    private var query:String{AccountLookup.term(term)}
    private var shown:[AccountHit]{
        let saved=SearchHistory.unique(faces+recent)
        let list=query.isEmpty ? saved:AccountLookup.combined(results,saved,term:query)
        return list.filter{$0.id != story.id}
    }
    private func photo(_ u:AccountHit,_ size:CGFloat)->some View {
        StoryAvatar(user:u,size:size)
            .overlay(Circle().strokeBorder(chosen?.id==u.id ? Color.blue:Color.clear,lineWidth:3))
            .overlay(alignment:.bottomTrailing){
                if chosen?.id==u.id{Image(systemName:"checkmark.circle.fill").foregroundStyle(.blue,.white)}
            }
    }
    private func shortcut(_ name:String,_ icon:String,_ bg:Color,_ run:@escaping ()->Void)->some View{
        Button(action:run){
            VStack(spacing:7){
                Image(systemName:icon).font(.system(size:23)).foregroundStyle(bg == Color(white:0.94) ? Color.black:Color.white)
                    .frame(width:64,height:64).background(bg,in:Circle())
                Text(name).font(.system(size:11,weight:.medium))
            }.frame(width:73)
        }
    }
    private var shortcuts:some View{
        ScrollView(.horizontal,showsIndicators:false){
            HStack(spacing:9){
                shortcut("WhatsApp","phone.bubble",.green){social = .whatsapp}
                shortcut(copied ? "Copied":"Copy link",copied ? "checkmark":"link",Color(white:0.94)){
                    UIPasteboard.general.url=link;copied=true
                }
                shortcut("Share to…","square.and.arrow.up",Color(white:0.94)){shareSystem=true}
                shortcut("Facebook","f.circle.fill",.blue){social = .facebook}
                shortcut("Messages","message.fill",.green){shareSystem=true}
            }.padding(.horizontal,9).padding(.vertical,14)
        }
    }
    private func pick(_ u:AccountHit){chosen=chosen?.id==u.id ? nil:u}
    private var list:some View{
        ScrollView{
            if mention {
                LazyVStack(spacing:4){
                    ForEach(shown){u in
                        Button{pick(u)}label:{
                            HStack(spacing:12){
                                photo(u,54)
                                VStack(alignment:.leading,spacing:4){
                                    Text(u.id).font(.system(size:15,weight:.semibold))
                                    if !u.name.isEmpty {Text(u.name).foregroundStyle(.secondary).font(.footnote)}
                                }.lineLimit(1)
                                Spacer()
                                Image(systemName:chosen?.id==u.id ? "checkmark.circle.fill":"circle")
                                    .foregroundStyle(chosen?.id==u.id ? Color.blue:Color.secondary).font(.system(size:23))
                            }.frame(height:65).contentShape(Rectangle())
                        }
                    }
                }.padding(.horizontal,14)
            } else {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:3),spacing:16){
                    ForEach(shown){u in
                        Button{pick(u)}label:{
                            VStack(spacing:8){
                                photo(u,72)
                                Text(u.name.isEmpty ? u.id:u.name).font(.system(size:12,weight:.medium))
                                    .multilineTextAlignment(.center).lineLimit(2).frame(height:29,alignment:.top)
                            }
                        }.accessibilityLabel("@"+u.id)
                    }
                }.padding(.horizontal,18).padding(.top,8)
            }
            if busy {ProgressView().padding()}
            else if shown.isEmpty {
                Text(query.isEmpty ? "Search for a username":"No matching accounts").font(.subheadline).foregroundStyle(.secondary).padding(.top,28)
            }
        }.scrollDismissesKeyboard(.interactively)
    }
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:8){
                HStack(spacing:7){
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search",text:$term).autocorrectionDisabled().textInputAutocapitalization(.never)
                    if !term.isEmpty{Button{term=""}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(.gray)}}
                }.padding(.horizontal,13).frame(height:44).background(Color(white:0.94),in:Capsule())
                if !mention {Button{chosen=nil;continueToStory=true}label:{Image(systemName:"person.2.badge.plus").frame(width:44,height:44).background(Color(white:0.94),in:Circle())}.accessibilityLabel("Open Instagram sharing")}
            }.padding(.horizontal,14).padding(.top,26).padding(.bottom,12)
            list
            Divider()
            if mention || chosen != nil {
                Button{continueToStory=true}label:{
                    Text(mention ? "Continue to Mention":"Continue to Send").font(.subheadline.bold()).foregroundStyle(.white)
                        .frame(maxWidth:.infinity).frame(height:44).background(Color.blue.opacity(chosen==nil ? 0.4:1),in:RoundedRectangle(cornerRadius:10))
                }.disabled(chosen==nil).padding(14)
            }else{shortcuts}
        }.background(.white).foregroundStyle(.black).buttonStyle(.plain).tint(.blue)
        .background{GeometryReader{_ in WebSurface(web:directory.web).frame(width:1180,height:920).opacity(0.001).allowsHitTesting(false).accessibilityHidden(true)}.clipped()}
        .task{recent=SearchHistory(profile:"/"+story.id+"/")?.load() ?? []}
        .task(id:query){
            let q=query
            results=[];chosen=nil;busy = !q.isEmpty
            guard !q.isEmpty else{return}
            try? await Task.sleep(nanoseconds:200_000_000)
            guard !Task.isCancelled else{return}
            let hits=await directory.search(q)
            if !Task.isCancelled && query==q {results=hits ?? [];busy=false}
        }
        .onDisappear{directory.web.stopLoading()}
        .sheet(isPresented:$shareSystem){StoryShare(link:link)}
        .sheet(item:$social){a in StorySocial(link:link,action:a).presentationDetents([.medium])}
        .sheet(isPresented:$continueToStory){StoryControlPage(link:link,action:mention ? .mention:.send,recipient:chosen?.id)}
    }
}

@MainActor private final class StoryAudiencePage:NSObject,ObservableObject,WKNavigationDelegate{
    let web:WKWebView
    private var target:URL?
    override init(){
        let config=WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = .all
        web=WKWebView(frame:.zero,configuration:config)
        super.init()
        web.navigationDelegate=self
        web.isUserInteractionEnabled=false
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void){
        if action.targetFrame?.isMainFrame==true,let url=action.request.url,Route.isSignIn(url){signedOut=true}
        guard let target,let url=action.request.url,action.targetFrame?.isMainFrame==true,
              url.scheme=="https",url.host==target.host,url.port==nil,url.path==target.path else{decisionHandler(.cancel);return}
        decisionHandler(.allow)
    }
    @Published private(set) var seen:Int?
    @Published private(set) var signedOut=false
    func load(_ story:ProfileStory,_ url:URL?)async->[StoryViewerRow]{
        guard !Task.isCancelled else{return []}
        stop();seen=nil;signedOut=false
        guard story.id==Route.creator,let page=story.canonicalStory(url?.absoluteString) else{return []}
        target=page
        web.load(URLRequest(url:page,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:10))
        var canOpen=true
        for _ in 0..<24{
            do{try await Task.sleep(nanoseconds:300_000_000)}catch{return []}
            if signedOut{return []}
            guard target==page,web.url?.path==page.path else{continue}
            let value=try? await web.callAsyncJavaScript(StoryViewerRow.readList,arguments:["expected":page.path,"mayOpen":canOpen],in:nil,contentWorld:.defaultClient)
            guard !Task.isCancelled,target==page,web.url?.path==page.path,
                  let result=value as? [String:Any] else{continue}
            if result["opened"] as? Bool==true{canOpen=false}
            if let n=result["seen"] as? Int,n>=0 {seen=n}
            if let data=result["rows"] as? [[String]],!data.isEmpty{
                let names=StoryViewerRow.decode(data,owner:story.id)
                if !names.isEmpty{return names}
            }
        }
        return []
    }
    func stop(){target=nil;web.stopLoading();web.pauseAllMediaPlayback()}
}

private struct StoryActivityPanel:View{
    let story:ProfileStory
    let frames:[ReelDelivery.StoryFrame]
    let initial:Int
    let link:URL
    let select:(Int)->Void
    let viewers:(Int,[AccountHit])->Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var audience=StoryAudiencePage()
    @State private var chosen:Int?
    @State private var chart=false
    @State private var stats=[Int:[String:Int]]()
    @State private var issue=[Int:String]()
    @State private var revision=0
    @State private var loadingStats=true
    @State private var webCounts=[Int:Int]()
    private var lookup:String{String(cursor)+"-"+String(revision)}
    private var visibleCount:Int?{webCounts[cursor] ?? stats[cursor]?["reach"]}
    @State private var rows=[StoryViewerRow]()
    @State private var busy=true
    @State private var tool:StoryAction?
    @State private var recipient:String?
    @State private var person:AccountHit?
    private var cursor:Int{chosen ?? (frames.isEmpty ? 0:initial)}
    private var selectedURL:URL{frames.indices.contains(cursor) ? frames[cursor].link ?? story.url:link}
    private var accent:Color{Color(red:0.22,green:0.22,blue:0.91)}
    private var replies:[StoryViewerRow]{rows.filter{!$0.reply.isEmpty}}
    private func thumbnail(_ i:Int)->some View{
        let large=cursor==i
        let item=frames.indices.contains(i) ? frames[i]:nil
        return Button{
            guard cursor != i else{return}
            rows=[];busy=true;loadingStats=true;chosen=i;select(i)
        }label:{
            ZStack(alignment:.bottom){
                Color.black
                AsyncImage(url:item?.preview){image in image.resizable().scaledToFill()}placeholder:{
                    Image(systemName:item?.video==true ? "video":"photo").foregroundStyle(.gray)
                }.frame(width:large ? 72:56,height:large ? 128:100).clipped()
                if let number=webCounts[i] ?? stats[i]?["reach"]{
                    Label(String(number),systemImage:"person.2").font(.system(size:12,weight:.medium))
                        .foregroundStyle(.white).shadow(radius:2).padding(.bottom,4)
                        .frame(maxWidth:.infinity).background(LinearGradient(colors:[.clear,.black.opacity(0.6)],startPoint:.top,endPoint:.bottom))
                        .accessibilityLabel((webCounts[i] != nil ? "Viewers ":"Accounts reached ")+String(number))
                }
            }.frame(width:large ? 72:56,height:large ? 128:100).clipShape(RoundedRectangle(cornerRadius:7))
        }.accessibilityLabel("Story \(i+1)").id(i)
    }
    private var strip:some View{
        VStack(spacing:0){
            HStack{
                Button{tool = .settings}label:{Image(systemName:"gearshape").frame(width:48,height:44)}
                Spacer()
                Button{dismiss()}label:{Image(systemName:"xmark").frame(width:48,height:44)}
            }.font(.system(size:21))
            GeometryReader{geo in
                ScrollViewReader{reader in
                    ScrollView(.horizontal,showsIndicators:false){
                        HStack(spacing:4){
                            ForEach(0..<max(1,frames.count),id:\.self){i in thumbnail(i)}
                        }.padding(.horizontal,max(0,geo.size.width/2-36))
                    }.onAppear{reader.scrollTo(cursor,anchor:.center)}
                    .onChange(of:cursor){i in withAnimation(.easeInOut(duration:0.2)){reader.scrollTo(i,anchor:.center)}}
                }
            }.frame(height:128)
            Rectangle().fill(.white).frame(width:16,height:16).rotationEffect(.degrees(45)).offset(y:8)
        }.background(Color(white:0.94))
    }
    private func tab(_ isChart:Bool)->some View{
        Button{chart=isChart}label:{
            HStack(spacing:7){
                Image(systemName:isChart ? "chart.bar":"person.2").font(.system(size:21))
                if !isChart,let reach=visibleCount{Text(String(reach)).font(.subheadline.bold())}
            }.frame(minWidth:40,minHeight:48).foregroundStyle(isChart==chart ? accent:Color.black)
                .overlay(alignment:.bottom){if isChart==chart{Rectangle().fill(accent).frame(height:2)}}
        }.accessibilityLabel(isChart ? "Insights":"Activity")
    }
    private var bar:some View{
        HStack(spacing:5){
            tab(true);tab(false);Spacer()
            Button{tool = .highlight}label:{Image(systemName:"diamond").overlay(Image(systemName:"star.fill").font(.caption2)).frame(width:40,height:48)}.accessibilityLabel("Highlight")
            Button{tool = .delete}label:{Image(systemName:"trash").frame(width:40,height:48)}.accessibilityLabel("Delete story")
        }.font(.system(size:21)).padding(.horizontal,9)
    }
    private func row(_ entry:StoryViewerRow,_ showReply:Bool)->some View{
        HStack(spacing:13){
            StoryAvatar(user:entry.user,size:44).overlay(alignment:.bottomTrailing){
                if entry.liked{Image(systemName:"heart.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white,.red).background(.white,in:Circle()).offset(x:3,y:3)}
            }
            VStack(alignment:.leading,spacing:2){
                Text(entry.id).font(.system(size:14,weight:.semibold))
                if showReply{Text(entry.reply).font(.system(size:14)).foregroundStyle(.secondary)}
            }
            Spacer()
            Button{person=entry.user}label:{Image(systemName:"ellipsis").frame(width:32,height:44)}
            Button{recipient=entry.id;tool = .send}label:{Image(systemName:"paperplane").frame(width:32,height:44)}
        }.padding(.vertical,3)
    }
    @ViewBuilder private var content:some View{
        if chart{
            Text("Story insights").font(.title3.bold())
            ForEach(["views","reach","replies"],id:\.self){key in
                if let n=stats[cursor]?[key]{
                    HStack{Text(key=="reach" ? "Accounts reached":key.capitalized);Spacer();Text(String(n)).bold()}.padding(.vertical,9)
                    Divider()
                }
            }
            if let count=webCounts[cursor]{HStack{Text("Viewers · Instagram");Spacer();Text(String(count)).bold()}}
        }else{
            Button{tool = .boost}label:{
                HStack(spacing:12){
                    Image(systemName:"arrow.up.right").frame(width:46,height:46).overlay(Circle().stroke(.gray.opacity(0.3)))
                    Text("Boost this story").font(.system(size:14,weight:.semibold));Spacer();Image(systemName:"chevron.right").foregroundStyle(.gray)
                }
            }.padding(.bottom,12)
            if let readings=stats[cursor],!readings.isEmpty{
                HStack(spacing:18){
                    ForEach(["views","reach","replies"],id:\.self){key in
                        if let n=readings[key]{
                            VStack(alignment:.leading,spacing:3){
                                Text(String(n)).font(.title3.bold()).monospacedDigit()
                                Text(key=="reach" ? "Reach":key.capitalized).font(.footnote).foregroundStyle(.secondary)
                            }.frame(maxWidth:.infinity,alignment:.leading)
                        }
                    }
                }.padding(.vertical,5)
                Divider()
            }
            if !replies.isEmpty || (stats[cursor]?["replies"] ?? 0)>0 {
                HStack{Text("Story replies").bold();Spacer();if let n=stats[cursor]?["replies"]{Text(String(n))}}
                ForEach(replies){item in row(item,true)}
            }
            Text("Who viewed this story").bold().padding(.top,8)
            ForEach(rows){item in row(item,false)}
            if !busy,rows.isEmpty{
                Text(audience.signedOut ? "Sign in to Instagram again to check viewers." :
                     (story.canonicalStory(selectedURL.absoluteString)==nil ? "Instagram didn’t return a link for this specific story. Select it in the story viewer." :
                     "The viewer list didn’t load. You can check it in the story viewer."))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        if loadingStats || (busy && !chart){ProgressView().frame(maxWidth:.infinity).padding(.vertical)}
        if let text=issue[cursor]{Text(text).font(.footnote).foregroundStyle(.secondary)}
        HStack{
            Button("Open story activity"){tool = .activity}
            Spacer()
            Button{reload()}label:{Label("Refresh",systemImage:"arrow.clockwise").font(.subheadline)}
                .disabled(loadingStats || busy)
        }.foregroundStyle(accent).padding(.vertical,12)
    }
    private func reload(){
        guard !Task.isCancelled else{return}
        issue[cursor]=nil;stats[cursor]=nil;webCounts[cursor]=nil
        busy=true;loadingStats=true;rows=[];viewers(cursor,[]);revision+=1
    }
    private func reason(_ error:Error)->String{
        guard let e=error as? ReelError else{return "Couldn’t reach Meta. Check your connection and refresh."}
        if e.belowThreshold{return "Meta hasn’t released these stats yet because there aren’t enough viewers."}
        switch e.graphCode{
        case 190:return "Your Meta connection expired. Reconnect to Meta to refresh insights."
        case 10,200:return "Meta denied access to insights. Check the Instagram insights permission."
        case 4,17,32,613:return "Meta’s request limit was reached. Refresh later."
        case let code?:return "Meta couldn’t return story insights (code "+String(code)+")."
        default:return "Meta couldn’t return story insights. Try refreshing."
        }
    }
    @MainActor private func loadStats()async{
        guard !Task.isCancelled else{return}
        let i=cursor
        guard frames.indices.contains(i),story.id==Route.creator else{
            loadingStats=false;issue[i]="Story insights need a matching Meta story. Open story activity to check Instagram.";return
        }
        guard !MetaIdentity.needsRenewal,let identity=MetaIdentity.read() else{
            loadingStats=false;issue[i]="Connect Meta with insights access to see story statistics.";return
        }
        let api=ReelDelivery(identity)
        defer{api.session.finishTasksAndInvalidate()}
        loadingStats=true;issue[i]=nil
        do{
            let result=try await api.storyActivity(frames[i])
            guard !Task.isCancelled,i==cursor else{return}
            stats[i]=result;loadingStats=false
            if result.isEmpty{issue[i]="Meta hasn’t returned metrics for this story. Refresh later.";return}
        }catch{
            guard !Task.isCancelled,i==cursor else{return}
            loadingStats=false;issue[i]=reason(error);return
        }
        // Only prefetch aggregate numbers for adjacent thumbnails, never their viewers.
        for j in [i+1,i-1,i+2,i-2,i+3,i-3] where frames.indices.contains(j) && stats[j]==nil {
            do{
                try await Task.sleep(nanoseconds:300_000_000)
                guard i==cursor,!MetaIdentity.needsRenewal else{return}
                let result=try await api.storyReach(frames[j])
                guard !Task.isCancelled,i==cursor else{return}
                if let result{stats[j]=["reach":result]}
            }catch{return}
        }
    }
    var body:some View{
        VStack(spacing:0){
            strip;bar
            ScrollView{LazyVStack(alignment:.leading,spacing:10){content}.padding(16)}
        }.foregroundStyle(.black).background(.white).buttonStyle(.plain)
        .background{WebSurface(web:audience.web).opacity(0.001).allowsHitTesting(false).accessibilityHidden(true)}
        .task(id:lookup){await loadStats()}
        .modifier(ForegroundRefresh(interval:90,enabled:!busy && !loadingStats && tool==nil && person==nil){
            Task{@MainActor in await loadStats()}
        })
        .task(id:lookup){
            let i=cursor
            busy=true
            let list=await audience.load(story,selectedURL)
            guard !Task.isCancelled,i==cursor else{return}
            webCounts[i]=audience.seen
            rows=list;busy=false;viewers(i,list.prefix(3).map(\.user))
            audience.stop()
        }
        .onDisappear{audience.stop()}
        .sheet(item:$tool,onDismiss:{recipient=nil}){action in
            if action == .highlight{HighlightEditor(finished:{})}
            else{StoryControlPage(link:selectedURL,action:action,recipient:recipient)}
        }
        .confirmationDialog(person?.id ?? "",isPresented:Binding(get:{person != nil},set:{if !$0{person=nil}}),titleVisibility:.visible){
            if let u=person{Button("Copy username"){UIPasteboard.general.string=u.id}}
            Button("Cancel",role:.cancel){}
        }
    }
}
