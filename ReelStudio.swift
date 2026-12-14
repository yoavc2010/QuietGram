import AVKit
import Foundation
import PhotosUI
import SwiftUI
import WebKit

struct ReelDraft: Codable,Identifiable {
    let id:UUID
    var caption:String
    var trial:Bool
    let saved:Date
    var options:ReelOptions?=nil
    var file:URL{Self.folder.appendingPathComponent(id.uuidString+".mp4")}
    var info:URL{Self.folder.appendingPathComponent(id.uuidString+".json")}
    private static var folder:URL {FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("ReelDrafts",isDirectory:true)}
    static func load()->[Self] {
        let files=(try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)) ?? []
        return files.filter{$0.pathExtension=="json"}.compactMap{f in
            guard let raw=try? Data(contentsOf:f),let d=try? JSONDecoder().decode(Self.self,from:raw),
                  d.info.lastPathComponent==f.lastPathComponent,FileManager.default.fileExists(atPath:d.file.path) else{return nil}
            return d
        }.sorted{$0.saved>$1.saved}
    }
    func store(_ movie:URL)throws {
        let manager=FileManager.default
        var path=Self.folder
        try manager.createDirectory(at:path,withIntermediateDirectories:true)
        var props=URLResourceValues();props.isExcludedFromBackup=true
        try path.setResourceValues(props)
        try manager.copyItem(at:movie,to:file)
        do {
            try manager.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:file.path)
            try JSONEncoder().encode(self).write(to:info,options:[.atomic,.completeFileProtection])
        } catch {try? manager.removeItem(at:file);throw error}
    }
    func remove() throws{
        try FileManager.default.removeItem(at:file)
        try FileManager.default.removeItem(at:info)
    }
}

struct ReelStudio:View {
    @Environment(\.dismiss) private var dismiss
    @State private var trial:Bool
    @State private var movie:URL?
    @State private var selected:PhotosPickerItem?
    @State private var camera=false
    @State private var sound=false
    @State private var drafts=[ReelDraft]()
    @State private var showingDrafts=false
    @State private var removing:ReelDraft?
    @State private var cut=StoryCut(limit:180)
    @State private var caption=""
    @State private var player:AVPlayer?
    @State private var busy=false
    @State private var rendered:ExportedStory?
    @State private var preview:UIImage?
    @State private var problem:String?
    @State private var publish=false
    @State private var options=ReelOptions()
    @State private var sending=false
    @State private var editingText=false
    @State private var text=""
    @State private var textY:CGFloat=0.55
    @State private var previewDraft=false
    @State private var setup=false
    let trialEntry:Bool
    @State private var discard=false
    @State private var job:Task<Void,Never>?
    @State private var owned=Set<URL>()
    private let blue=Color(red:0.28,green:0.36,blue:1)
    let studioTab:Binding<StudioTab>?
    let exit:(()->Void)?
    init(trial:Bool,studioTab:Binding<StudioTab>?=nil,exit:(()->Void)?=nil){
        self.trialEntry=trial;self.studioTab=studioTab;self.exit=exit;_trial=State(initialValue:trial)
    }
    private func leave(){if let exit{exit()}else{dismiss()}}
    private func cleanup(){
        job?.cancel();player?.pause();player=nil
        if let audio=cut.music?.file {try? FileManager.default.removeItem(at:audio)}
        for file in owned {try? FileManager.default.removeItem(at:file)}
        owned.removeAll()
    }
    private func startOver(){
        cleanup();options=ReelOptions();text="";textY=0.55;trial=trialEntry;selected=nil;movie=nil;cut=StoryCut(limit:180);caption="";rendered=nil;preview=nil;busy=false
    }
    private func track(_ file:URL)async throws{
        let secs=try await StoryVideo.measure(file,audio:false)
        try Task.checkCancellation()
        cut.setMovie(secs);movie=file;player=AVPlayer(url:file)
        player?.currentItem?.forwardPlaybackEndTime=StoryVideo.time(cut.length);player?.play()
    }
    private func importVideo(_ item:PhotosPickerItem){
        job?.cancel();busy=true
        job=Task{@MainActor in
            defer{if !Task.isCancelled{busy=false}}
            do{
                guard let file=try await item.loadTransferable(type:StoryMovie.self)?.url else{throw MovieProblem.source}
                if Task.isCancelled {try? FileManager.default.removeItem(at:file);return}
                owned.insert(file);try await track(file)
            }catch{if !Task.isCancelled{problem="Couldn’t open this video. Try another clip.";selected=nil}}
        }
    }
    private func render(save:Bool){
        guard let movie,!busy,!sending else{return}
        player?.pause();busy=true
        job=Task{@MainActor in
            defer{if !Task.isCancelled{busy=false}}
            do{
                let url:URL
                if let export=rendered {url=export.url}
                else {
                    let overlay:CGImage?
                    if text.isEmpty{overlay=nil}else{
                        guard let cg=renderTitle() else{throw MovieProblem.encoding}
                        overlay=cg
                    }
                    url=try await StoryVideo.export(movie:movie,photo:nil,cut:cut,overlay:overlay)
                    if Task.isCancelled {try? FileManager.default.removeItem(at:url);return}
                    owned.insert(url)
                }
                if save {
                    let draft=ReelDraft(id:UUID(),caption:caption,trial:trial,saved:Date(),options:options)
                    try await Task.detached(priority:.userInitiated){try draft.store(url)}.value
                    if !Task.isCancelled {drafts=ReelDraft.load();startOver();showingDrafts=true}
                } else {
                    let gen=AVAssetImageGenerator(asset:AVURLAsset(url:url))
                    gen.appliesPreferredTrackTransform=true;gen.maximumSize=CGSize(width:390,height:690)
                    options.coverMS=min(options.coverMS,max(0,Int(cut.length*1000)-50))
                    if let cg=try? await gen.image(at:StoryVideo.time(Double(options.coverMS)/1000)).image {preview=UIImage(cgImage:cg)}
                    guard !Task.isCancelled else{return}
                    rendered=ExportedStory(url:url);player=AVPlayer(url:url)
                }
            }catch{if !Task.isCancelled {problem="The video could not be prepared. Check storage and try again."}}
        }
    }
    private var header:some View {
        HStack {
            Button{
                if rendered != nil{player?.pause();rendered=nil;preview=nil;player=movie.map{AVPlayer(url:$0)};resume()}
                else if movie != nil{discard=true}
                else if showingDrafts{showingDrafts=false}
                else{leave()}
            }label:{Image(systemName:movie==nil && !showingDrafts ? "xmark":"chevron.left").frame(width:44,height:44).modifier(DockGlass())}
                .accessibilityLabel("Back")
            Spacer()
            Text(showingDrafts ? "Drafts":"New reel").font(.system(size:17,weight:.bold))
            Spacer()
            if movie==nil && !showingDrafts{
                Button{setup=true}label:{Image(systemName:"gearshape").font(.system(size:21)).frame(width:44,height:44)}
                    .accessibilityLabel("Connect Meta for publishing")
            }else{Color.clear.frame(width:44,height:44)}
        }.padding(.horizontal,16).frame(height:56)
    }
    private var gallery:some View {
        VStack(spacing:10){
            HStack(spacing:12){
                PhotosPicker(selection:$selected,matching:.videos){
                    HStack(spacing:5){Text("Recents").font(.headline);Image(systemName:"chevron.down").font(.caption)}
                }
                Spacer()
                if trial{Text("Trial").font(.subheadline.bold()).foregroundStyle(.white).padding(.horizontal,12).padding(.vertical,6).background(blue,in:Capsule())}
                Button{showingDrafts=true}label:{Label("Drafts",systemImage:"square.on.square").font(.system(size:13,weight:.semibold)).padding(.horizontal,11).frame(height:32).background(Color.white.opacity(0.15),in:Capsule())}
                if UIImagePickerController.isSourceTypeAvailable(.camera){
                    Button{camera=true}label:{Image(systemName:"camera").frame(width:40,height:44)}
                }
            }.padding(.horizontal,14)
            if #available(iOS 17.0,*){
                PhotosPicker(selection:$selected,matching:.videos){Text("Choose video")}
                    .photosPickerStyle(.inline).photosPickerDisabledCapabilities(.selectionActions)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            }else{PhotosPicker("Choose video",selection:$selected,matching:.videos).buttonStyle(.bordered);Spacer()}
        }.onChange(of:selected){item in if let item {importVideo(item)}}
    }
    private var draftsList:some View{
        List{
            if drafts.isEmpty{Text("Your saved drafts will appear here.").foregroundStyle(.secondary)}
            ForEach(drafts){draft in
                Button{
                    showingDrafts=false;trial=trialEntry || draft.trial;caption=draft.caption;options=draft.options ?? ReelOptions()
                    busy=true;job=Task{@MainActor in
                        defer{busy=false}
                        do{try await track(draft.file)}
                        catch{problem="Couldn’t load this draft."}
                    }
                }label:{
                    HStack(spacing:14){
                        Image(systemName:"play.rectangle.fill").font(.title2)
                        VStack(alignment:.leading,spacing:4){
                            Text(draft.caption.isEmpty ? (draft.trial ? "Trial reel":"Reel"):draft.caption).lineLimit(1)
                            Text((draft.trial ? "Trial · ":"")+draft.saved.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.swipeActions{Button("Delete",role:.destructive){removing=draft}}
            }
        }.listStyle(.plain)
    }
    private func renderTitle()->CGImage?{
        let image=ImageRenderer(content:titleLayer.frame(width:360,height:640))
        image.scale=3
        return image.cgImage
    }
    private var titleLayer:some View{
        GeometryReader{g in
            if !text.isEmpty{
                Text(text).font(.system(size:g.size.width*0.065,weight:.bold)).multilineTextAlignment(.center)
                    .foregroundStyle(.white).shadow(color:.black,radius:3).lineLimit(5).minimumScaleFactor(0.60)
                    .frame(width:g.size.width*0.9).position(x:g.size.width/2,y:g.size.height*textY)
            }
        }
    }
    private func tool(_ icon:String,_ name:String,_ action:@escaping ()->Void)->some View{
        Button(action:action){VStack(spacing:5){
            Image(systemName:icon).font(.system(size:20,weight:.medium)).frame(width:62,height:40).background(.black.opacity(0.55),in:RoundedRectangle(cornerRadius:10))
            Text(name).font(.system(size:11,weight:.semibold))
        }}
    }
    private func resume(){
        player?.seek(to:StoryVideo.time(cut.start))
        player?.currentItem?.forwardPlaybackEndTime=StoryVideo.time(cut.start+cut.length)
        player?.play()
    }
    private var edit:some View{
        VStack(spacing:0){
            ZStack{
                Color.black
                Color.clear.aspectRatio(9.0/16,contentMode:.fit)
                    .overlay{ReelPlayback(player:player,fill:cut.fill)}
                    .clipped().overlay{titleLayer.allowsHitTesting(false)}
                    .contentShape(Rectangle()).onTapGesture{
                        if player?.timeControlStatus == .playing{player?.pause()}
                        else{if (player?.currentTime().seconds ?? 0)>=cut.start+cut.length-0.05{resume()}else{player?.play()}}
                    }
                VStack{
                    HStack{
                        Button{discard=true}label:{Image(systemName:"xmark").font(.title3).frame(width:44,height:44).background(.black.opacity(0.4),in:Circle())}
                        Spacer()
                        if trial{Text("Trial").font(.subheadline.bold()).padding(9).background(.black.opacity(0.45),in:Capsule())}
                    }.padding(.horizontal,12).padding(.top,7)
                    Spacer()
                    VStack(spacing:7){
                        Image(systemName:"chevron.up")
                        Text(cut.movieSeconds>cut.limit ? "Choose up to 3 minutes":"Swipe up to edit").font(.system(size:12,weight:.semibold))
                    }.shadow(radius:3)
                    HStack(spacing:9){
                        tool("music.note","Audio"){player?.pause();sound=true}
                        tool("textformat","Text"){player?.pause();editingText=true}
                        tool("scissors","Trim"){player?.pause();sound=true}
                        tool("aspectratio",cut.fill ? "Fill":"Fit"){cut.fill.toggle()}
                        tool("play.rectangle","Preview"){player?.pause();previewDraft=true}
                    }.padding(.bottom,14)
                }.background(LinearGradient(colors:[.clear,.black.opacity(0.62)],startPoint:UnitPoint(x:0.5,y:0.77),endPoint:.bottom).allowsHitTesting(false))
            }.clipShape(RoundedRectangle(cornerRadius:20)).gesture(DragGesture(minimumDistance:45).onEnded{v in
                if v.translation.height < -55{player?.pause();sound=true}
            })
            HStack{
                Button("Edit video"){player?.pause();sound=true}.padding(.horizontal,15).frame(height:43).background(Color(white:0.14),in:Capsule())
                Spacer()
                Button{render(save:false)}label:{HStack{Text("Next");Image(systemName:"arrow.right")}.padding(.horizontal,16).frame(height:43).background(blue,in:Capsule())}
            }.font(.system(size:14,weight:.semibold)).padding(.horizontal,14).padding(.vertical,12)
        }.foregroundStyle(.white)
    }
    @ViewBuilder private var settings:some View {
        if let rendered{
            ReelReview(file:rendered.url,initial:preview,caption:$caption,trial:$trial,options:$options,
                save:{render(save:true)},web:{if !trial{publish=true}},sent:{cleanup();leave()},sending:$sending)
        }
    }
    var body:some View{
        VStack(spacing:0){
            if movie==nil || rendered != nil{header.disabled(sending)}
            if showingDrafts{draftsList}
            else if movie==nil{gallery}
            else if rendered != nil{settings}
            else{edit}
            if let studioTab,movie==nil && !showingDrafts{StudioSwitcher(tab:studioTab).padding(.vertical,4)}
        }.environment(\.layoutDirection,.leftToRight).buttonStyle(.plain)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background((rendered==nil ? Color.black:Color.white).ignoresSafeArea())
        .environment(\.colorScheme,rendered==nil ? .dark:.light)
        .preferredColorScheme(rendered==nil ? .dark:.light)
        .interactiveDismissDisabled(sending)
        .disabled(busy)
        .overlay{
            if busy {
                ZStack {
                    Color.black.opacity(0.24).ignoresSafeArea()
                    VStack(spacing:16){ProgressView();Button("Cancel"){job?.cancel();busy=false;selected=nil}}
                        .padding(28).background(.regularMaterial,in:RoundedRectangle(cornerRadius:20))
                }
            }
        }
        .onAppear{drafts=ReelDraft.load()}
        .onDisappear{player?.pause()}
        .onChange(of:movie){v in if v != nil{showingDrafts=false}}
        .sheet(isPresented:$setup){ReelConnection()}
        .sheet(isPresented:$sound,onDismiss:resume){SoundEditor(cut:$cut,movie:movie)}
        .sheet(isPresented:$editingText,onDismiss:resume){
            NavigationStack{
                Form{
                    TextField("Add text",text:$text,axis:.vertical).lineLimit(1...5)
                    Text("Vertical position");Slider(value:$textY,in:0.15...0.82)
                    Button("Remove text"){text="";editingText=false}
                }.navigationTitle("Text").navigationBarTitleDisplayMode(.inline).toolbar{Button("Done"){editingText=false}}
            }.presentationDetents([.medium])
        }
        .sheet(isPresented:$previewDraft,onDismiss:resume){
            if let movie{ReelPreview(movie:movie,cut:cut,layer:text.isEmpty ? nil:renderTitle())}
        }
        .fullScreenCover(isPresented:$camera){
            Capture(videoOnly:true,movies:true){_,url in
                camera=false
                if let url {
                    do{
                        let dest=StoryVideo.output("mov");try FileManager.default.copyItem(at:url,to:dest);owned.insert(dest)
                        job=Task{@MainActor in do{try await track(dest)}catch{problem="Couldn’t open this recording."}}
                    }catch{problem="Couldn’t import the recording."}
                }
            }.ignoresSafeArea()
        }
        .fullScreenCover(isPresented:$publish){
            if let rendered,!trial {InstagramReelUpload(file:rendered.url,caption:caption)}
        }
        .alert("Reel",isPresented:Binding(get:{problem != nil},set:{if !$0{problem=nil}})){Button("OK"){}}message:{Text(problem ?? "")}
        .confirmationDialog("Remove this draft?",isPresented:Binding(get:{removing != nil},set:{if !$0{removing=nil}}),presenting:removing){d in
            Button("Delete draft",role:.destructive){do{try d.remove();drafts=ReelDraft.load()}catch{problem="Couldn’t remove this draft."}}
        }
        .confirmationDialog("Keep editing?",isPresented:$discard){
            Button("Save draft"){render(save:true)}
            Button("Choose another video",role:.destructive){startOver()}
            Button("Close",role:.destructive){cleanup();leave()}
            Button("Cancel",role:.cancel){}
        }
    }
}

// Limit the editor to the signed-in creator profile. Only a tap on the real
// file picker can attach the chosen export. No script presses Next or Share.
final class IGPostPage:NSObject,ObservableObject,WKUIDelegate,WKNavigationDelegate {
    let web:WKWebView
    let file:URL
    @Published var ready=false
    @Published var issue=false
    @Published var attach=false
    private var pending:(@MainActor ([URL]?)->Void)?
    init(file:URL){
        self.file=file
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.allowsInlineMediaPlayback=true
        web=WKWebView(frame:CGRect(x:0,y:0,width:1180,height:902),configuration:config)
        super.init()
        web.navigationDelegate=self;web.uiDelegate=self;web.allowsLinkPreview=false
        web.scrollView.contentInsetAdjustmentBehavior = .never
    }
    func webView(_ w:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
        guard action.targetFrame?.isMainFrame==true,let url=action.request.url,
              url.host=="www.instagram.com",Route(url) == .page,
              url.path=="/"+Route.creator || url.path.hasPrefix("/create/") || url.path=="/create" else{
            decisionHandler(.cancel);return
        }
        decisionHandler(.allow)
    }
    @available(iOS 18.4,*)
    func webView(_ w:WKWebView,runOpenPanelWith parameters:WKOpenPanelParameters,initiatedByFrame frame:WKFrameInfo,completionHandler:@escaping @MainActor ([URL]?)->Void){
        guard ready,pending==nil,w===web,frame.isMainFrame,frame.securityOrigin.protocol=="https",
              frame.securityOrigin.host=="www.instagram.com",w.url?.host=="www.instagram.com",
              !parameters.allowsDirectories else{completionHandler(nil);return}
        pending=completionHandler;attach=true
    }
    @MainActor func resolve(_ yes:Bool){
        let call=pending;pending=nil
        if yes,web.url?.host=="www.instagram.com" {call?([file])}else{call?(nil)}
    }
    private static let locate = #"""
    if(location.origin!=='https://www.instagram.com')return 'blocked';
    const visible=n=>n.getBoundingClientRect().width>0 && n.getBoundingClientRect().height>0;
    const text=n=>(n.innerText||n.getAttribute("aria-label")||"").trim();
    const modal=[...document.querySelectorAll('[role=dialog],dialog[open]')].find(n=>visible(n) &&
       (/create new post|new reel|select from computer|יצירת פוסט|בחירה מהמחשב/i.test(text(n)) ||
        n.querySelector('input[type=file][accept*="video"]')));
    if(modal && window.qgPostStarted){
      const style=document.createElement('style');
      style.textContent='body *:not(:has([role=dialog],dialog[open])):not([role=dialog],dialog[open],[role=dialog] *,dialog[open] *){visibility:hidden!important;pointer-events:none!important}';
      document.head.appendChild(style);
      const viewport=document.querySelector('meta[name=viewport]')||document.createElement('meta');
      viewport.name='viewport';viewport.content='width=720, user-scalable=yes';if(!viewport.isConnected)document.head.appendChild(viewport);
      return 'editor';
    }
    if(location.pathname.replace(/\/+$/,'')!=="/"+owner)return 'wait';
    if(!document.querySelector('a[href*="/accounts/edit"],a[href*="/archive/stories"]'))return 'profile';
    const buttons=[...document.querySelectorAll('button,[role=button],a,[role=link],[tabindex="0"]')].filter(n=>!n.closest('article,footer') && visible(n));
    if(!window.qgPostStarted){
      const create=buttons.find(n=>!n.closest('main,[role=main],article,footer,[role=dialog]') &&
        (/^(create|new post|post|יצירה|פוסט|פוסט חדש|יצירת פוסט)$/i.test(text(n)) ||
        /^(create|new post|post|יצירה|פוסט|פוסט חדש)$/i.test(n.querySelector('svg')?.getAttribute('aria-label')||'')));
      if(!create)return 'missing';
      window.qgPostStarted=true;
      window.qgPickedPost=/^(new post|post|פוסט|פוסט חדש)$/i.test(text(create)) || /^(new post|post|פוסט|פוסט חדש)$/i.test(create.querySelector('svg')?.getAttribute('aria-label')||'');
      create.click();return 'create';
    }
    const post=buttons.find(n=>/^(post|פוסט)$/i.test(text(n)) && n.closest('[role=menu]') && !n.closest('main,header,[role=dialog]') && !document.querySelector('input[type=file]'));
    if(post && !window.qgPickedPost){window.qgPickedPost=true;post.click();return 'post'}
    return 'waiting';
    """#
    @MainActor func start() async {
        ready=false;issue=false
        guard let url=PersonalSurface.account(Route.creator) else{issue=true;return}
        web.load(URLRequest(url:url.appending(queryItems:[URLQueryItem(name:"hl",value:"en")])))
        var last=""
        for _ in 0..<46 {
            try? await Task.sleep(nanoseconds:380_000_000)
            guard !Task.isCancelled else{return}
            let stage=try? await web.callAsyncJavaScript(Self.locate,arguments:["owner":Route.creator],in:nil,contentWorld:.defaultClient) as? String
            if let stage,stage != last {
                last=stage
                #if DEBUG
                print("QG35 editor",stage)
                #endif
            }
            if stage=="editor"{ready=true;return}
        }
        issue=true
    }
}

struct InstagramReelUpload:View{
    @Environment(\.dismiss) private var dismiss
    @StateObject private var page:IGPostPage
    let file:URL
    let caption:String
    @State private var useMeta=false
    @State private var copied=false
    @State private var generation=0
    let photo:Bool
    init(file:URL,caption:String,photo:Bool=false){
        self.photo=photo
        self.file=file;self.caption=caption
        _page=StateObject(wrappedValue:IGPostPage(file:file))
    }
    var body:some View{
        VStack(spacing:8){
            HStack{
                Button("Back"){dismiss()}.frame(height:44)
                Spacer()
                Text("Instagram").font(.headline)
                Spacer()
                Button("Meta"){useMeta=true}.frame(height:44).opacity(photo ? 0:1).disabled(photo).accessibilityHidden(photo)
            }.padding(.horizontal,16)
            if !caption.isEmpty {
                Button(copied ? "Copied · Paste into caption":"Copy caption"){
                    UIPasteboard.general.string=caption;copied=true
                }
            }
            Text(photo ? "Choose Select from computer to attach your photo. Review it before sharing.":"Choose Select from computer to attach your edited reel. Check the account and caption before sharing.").font(.footnote).multilineTextAlignment(.center).padding(.horizontal)
            GeometryReader { geo in
              ZStack{
                WebSurface(web:page.web).frame(width:page.ready ? nil:1180,height:page.ready ? nil:902).frame(maxWidth:.infinity,maxHeight:.infinity).opacity(page.ready ? 1:0.001).allowsHitTesting(page.ready).accessibilityHidden(!page.ready)
                if page.issue {
                    VStack(spacing:14){
                        Text("Instagram’s editor didn’t open.").font(.headline)
                        Button("Try again"){generation+=1}
                        if !photo{Button("Open Meta Business Suite"){useMeta=true}}
                    }
                }else if !page.ready{ProgressView("Opening Instagram…")}
              }.frame(width:geo.size.width,height:geo.size.height).clipped()
            }
        }.task(id:generation){await page.start()}
        .onDisappear{page.resolve(false)}
        .alert(photo ? "Attach this photo to Instagram?":"Attach this reel to Instagram?",isPresented:$page.attach){
            Button("Attach"){page.resolve(true)}
            Button("Cancel",role:.cancel){page.resolve(false)}
        }message:{Text(photo ? "The photo will be attached to the Instagram form. You decide when to share.":"Your edited video will be attached to the form at instagram.com. Only tap Share when you are ready.")}
        .fullScreenCover(isPresented:$useMeta){ProfessionalView(upload:file,reel:true)}
    }
}

struct ReelPlayback:UIViewRepresentable {
    let player:AVPlayer?
    let fill:Bool
    final class Surface:UIView {
        override class var layerClass:AnyClass{AVPlayerLayer.self}
        var video:AVPlayerLayer{layer as! AVPlayerLayer}
    }
    func makeUIView(context:Context)->Surface{Surface()}
    func updateUIView(_ view:Surface,context:Context){
        view.video.player=player;view.video.videoGravity=fill ? .resizeAspectFill:.resizeAspect
    }
    static func dismantleUIView(_ view:Surface,coordinator:()){view.video.player=nil}
}
private struct ReelPreview:View {
    let movie:URL
    let cut:StoryCut
    let layer:CGImage?
    @Environment(\.dismiss) private var dismiss
    @State private var file:URL?
    @State private var player:AVPlayer?
    @State private var failed=false
    var body:some View{
        ZStack{
            Color.black.ignoresSafeArea()
            if let player{VideoPlayer(player:player)}
            else if failed{Text("Preview unavailable").foregroundStyle(.white)}
            else{ProgressView().tint(.white)}
        }.overlay(alignment:.topLeading){
            Button{dismiss()}label:{Image(systemName:"xmark").padding().foregroundStyle(.white).background(.black.opacity(0.5),in:Circle())}.padding()
        }.task{
            do{
                let url=try await StoryVideo.export(movie:movie,photo:nil,cut:cut,overlay:layer)
                if Task.isCancelled{try? FileManager.default.removeItem(at:url);return}
                file=url;player=AVPlayer(url:url);player?.play()
            }catch{failed=true}
        }.onDisappear{player?.pause();player=nil;if let file{try? FileManager.default.removeItem(at:file)}}
    }
}
