import SwiftUI
import WebKit
import PhotosUI
@preconcurrency import AVFoundation

// One live camera, owned only by the visible Story scene.
// Capture state is serialized on queue; published values change on the main queue.
final class StudioLens:NSObject,@unchecked Sendable,ObservableObject,AVCapturePhotoCaptureDelegate,AVCaptureFileOutputRecordingDelegate {
    let session=AVCaptureSession()
    private let queue=DispatchQueue(label:"quietgram.camera",qos:.userInitiated)
    private let photoOutput=AVCapturePhotoOutput()
    private let movieOutput=AVCaptureMovieFileOutput()
    private var videoInput:AVCaptureDeviceInput?
    private var audioInput:AVCaptureDeviceInput?
    private var looping=false
    private var active=false
    @Published var ready=false
    @Published var denied=false
    @Published var recording=false
    @Published var busy=false
    @Published var flash=false
    @Published var supportsFlash=false
    @Published var problem:String?
    @Published var still:UIImage?
    @Published var video:URL?
    @MainActor func open() async {
        let front=UserDefaults.standard.bool(forKey:"camera.front")
        let allowed=await AVCaptureDevice.requestAccess(for:.video)
        guard allowed,!Task.isCancelled else{denied = !allowed;return}
        queue.async{[self] in
            active=true
            if videoInput==nil{configure(front ? .front:.back)}
            guard videoInput != nil else{DispatchQueue.main.async{self.denied=true};return}
            if !session.isRunning{session.startRunning()}
            let ok=session.isRunning
            DispatchQueue.main.async{self.ready=ok;self.denied = !ok}
        }
    }
    @MainActor func stop(){
        ready=false;busy=false;recording=false
        queue.async{[self] in
            active=false
            if movieOutput.isRecording{movieOutput.stopRecording()}
            if session.isRunning{session.stopRunning()}
        }
    }
    private func configure(_ position:AVCaptureDevice.Position){
        guard let device=AVCaptureDevice.default(.builtInWideAngleCamera,for:.video,position:position),
              let input=try? AVCaptureDeviceInput(device:device) else{return}
        session.beginConfiguration()
        defer{session.commitConfiguration()}
        if session.canSetSessionPreset(.high){session.sessionPreset = .high}
        if let old=videoInput{session.removeInput(old)}
        if session.canAddInput(input){session.addInput(input);videoInput=input}
        else if let old=videoInput,session.canAddInput(old){session.addInput(old)}
        for output in [photoOutput as AVCaptureOutput,movieOutput as AVCaptureOutput]{
            if !session.outputs.contains(output),session.canAddOutput(output){session.addOutput(output)}
            if let c=output.connection(with:.video){
                if c.isVideoOrientationSupported {c.videoOrientation = .portrait}
                if c.isVideoMirroringSupported {c.automaticallyAdjustsVideoMirroring=false;c.isVideoMirrored=videoInput?.device.position == .front}
            }
        }
        let hasFlash=videoInput?.device.hasFlash==true
        DispatchQueue.main.async{self.supportsFlash=hasFlash;self.flash=false}
    }
    @MainActor func flip(){
        guard ready,!recording,!busy else{return}
        busy=true
        queue.async{[self] in
            configure(videoInput?.device.position == .front ? .back:.front)
            DispatchQueue.main.async{self.busy=false}
        }
    }
    @MainActor func snap(){
        guard ready,!recording,!busy else{return}
        let useFlash=flash
        busy=true
        queue.async{[self] in
            guard active,photoOutput.connection(with:.video) != nil else{fail();return}
            let opts=AVCapturePhotoSettings()
            if useFlash,photoOutput.supportedFlashModes.contains(.on){opts.flashMode = .on}
            photoOutput.capturePhoto(with:opts,delegate:self)
        }
    }
    private func fail(){
        DispatchQueue.main.async{self.busy=false;self.recording=false;self.problem="Couldn’t capture this time. Try again or choose from your library."}
    }
    func photoOutput(_ output:AVCapturePhotoOutput,didFinishProcessingPhoto photo:AVCapturePhoto,error:Error?){
        guard error==nil,let data=photo.fileDataRepresentation(),let image=UIImage(data:data) else{fail();return}
        DispatchQueue.main.async{self.busy=false;self.still=image}
    }
    @MainActor func record(loop:Bool) async {
        guard ready,!busy,!recording else{return}
        busy=true
        let audio=loop ? false:await AVCaptureDevice.requestAccess(for:.audio)
        guard !Task.isCancelled else{busy=false;return}
        if !audio && !loop{busy=false;problem="Allow microphone access in Settings to record a video with sound.";return}
        queue.async{[self] in
            guard active,!movieOutput.isRecording else{fail();return}
            if audio && audioInput==nil,let device=AVCaptureDevice.default(for:.audio),let input=try? AVCaptureDeviceInput(device:device),session.canAddInput(input){
                session.beginConfiguration();session.addInput(input);audioInput=input;session.commitConfiguration()
            }
            if let mic=movieOutput.connection(with:.audio){mic.isEnabled=audio}
            guard let c=movieOutput.connection(with:.video),(!audio || audioInput != nil) else{fail();return}
            if c.isVideoOrientationSupported{c.videoOrientation = .portrait}
            looping=loop
            movieOutput.maxRecordedDuration=StoryVideo.time(loop ? 1.1:60)
            movieOutput.startRecording(to:StoryVideo.output("mov"),recordingDelegate:self)
        }
    }
    @MainActor func end(){
        guard recording else{return}
        busy=true
        queue.async{[self] in if movieOutput.isRecording{movieOutput.stopRecording()}}
    }
    func fileOutput(_ output:AVCaptureFileOutput,didStartRecordingTo fileURL:URL,from connections:[AVCaptureConnection]){
        DispatchQueue.main.async{self.recording=true;self.busy=false}
    }
    func fileOutput(_ output:AVCaptureFileOutput,didFinishRecordingTo fileURL:URL,from connections:[AVCaptureConnection],error:Error?){
        queue.async{[self] in
            if let mic=audioInput{
                session.beginConfiguration();session.removeInput(mic);audioInput=nil;session.commitConfiguration()
            }
            guard active else{try? FileManager.default.removeItem(at:fileURL);return}
            guard error==nil || (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true else {
                try? FileManager.default.removeItem(at:fileURL);fail();return
            }
            let loop=looping
            DispatchQueue.main.async{self.recording=false;self.busy=true}
            Task{
                do{
                    let result=loop ? try await Self.bounce(fileURL):fileURL
                    queue.async{
                        guard self.active else{try? FileManager.default.removeItem(at:result);return}
                        DispatchQueue.main.async{self.video=result;self.busy=false}
                    }
                }catch{self.fail()}
            }
        }
    }
    private static func bounce(_ url:URL) async throws ->URL{
        defer{try? FileManager.default.removeItem(at:url)}
        let seconds=try await StoryVideo.measure(url,audio:false)
        let generator=AVAssetImageGenerator(asset:AVURLAsset(url:url))
        generator.appliesPreferredTrackTransform=true
        generator.maximumSize=CGSize(width:720,height:1280)
        generator.requestedTimeToleranceAfter=StoryVideo.time(0.04)
        generator.requestedTimeToleranceBefore=StoryVideo.time(0.04)
        var frames=[CGImage]()
        for index in 0..<16 {
            let sample=try await generator.image(at:StoryVideo.time(seconds*Double(index)/16))
            frames.append(sample.image)
        }
        let sequence=frames+frames.dropFirst().dropLast().reversed()
        let file=StoryVideo.output("mp4")
        do{
            try await StoryVideo.still(frames[0],seconds:4,to:file,loop:sequence)
            return file
        }catch{try? FileManager.default.removeItem(at:file);throw error}
    }
}

struct StudioPreview:UIViewRepresentable {
    let session:AVCaptureSession
    final class Preview:UIView {
        override class var layerClass: AnyClass {AVCaptureVideoPreviewLayer.self}
        var video:AVCaptureVideoPreviewLayer{layer as! AVCaptureVideoPreviewLayer}
    }
    func makeUIView(context:Context)->Preview{
        let v=Preview();v.video.videoGravity = .resizeAspectFill;v.video.session=session
        return v
    }
    func updateUIView(_ view:Preview,context:Context){}
    static func dismantleUIView(_ view:Preview,coordinator:()){view.video.session=nil}
}


enum StudioTab:String,CaseIterable {case post="POST",story="STORY",reel="REEL",live="LIVE"}
struct StudioSwitcher:View {
    @Binding var tab:StudioTab
    var body:some View {
        HStack(spacing:1){
            ForEach(StudioTab.allCases,id:\.self){item in
                Button{tab=item}label:{
                    Text(item.rawValue).font(.system(size:13,weight:tab==item ? .semibold:.regular))
                        .tracking(0.6).foregroundStyle(.white.opacity(tab==item ? 1:0.54))
                        .lineLimit(1).minimumScaleFactor(0.78).padding(.horizontal,4).frame(minWidth:40,minHeight:44).contentShape(Rectangle())
                }.accessibilityAddTraits(tab==item ? .isSelected:[])
            }
        }.buttonStyle(.plain).padding(.horizontal,5)
        .background(.black.opacity(tab == .story ? 0:0.7),in:Capsule()).environment(\.layoutDirection,.leftToRight)
    }
}

struct StudioCamera:View {
    let close:()->Void
    let create:()->Void
    let choose:(PhotosPickerItem)->Void
    let photo:(UIImage)->Void
    let video:(URL)->Void
    @State private var tab:StudioTab = .story
    var body:some View {
        Group{
            switch tab{
            case .story:StoryLensView(tab:$tab,close:close,create:create,choose:choose,photo:photo,video:video)
            case .post:NewPhotoPost(tab:$tab,close:close)
            case .reel:ReelStudio(trial:false,studioTab:$tab,exit:close)
            case .live:LiveSetup(tab:$tab,close:close)
            }
        }.preferredColorScheme(.dark).background(Color.black.ignoresSafeArea())
        .environment(\.layoutDirection,.leftToRight)
    }
}

private struct StoryLensView:View {
    enum Tool:String {case story,boomerang,layout,hands}
    @Binding var tab:StudioTab
    let close:()->Void
    let create:()->Void
    let choose:(PhotosPickerItem)->Void
    let photo:(UIImage)->Void
    let video:(URL)->Void
    @StateObject private var lens=StudioLens()
    @State private var mode:Tool = .story
    @State private var shots=[UIImage]()
    @State private var library:PhotosPickerItem?
    @State private var settings=false
    @State private var delay=0
    @State private var countdown=0
    @State private var capture:Task<Void,Never>?
    @AppStorage("camera.storyGrid") private var grid=false
    @AppStorage("camera.right") private var right=false
    @State private var backgrounded=false
    @Environment(\.scenePhase) private var phase
    private var locked:Bool{lens.recording || lens.busy || countdown>0}
    private func select(_ tool:Tool){
        if !shots.isEmpty && tool != .layout{return}
        mode=mode==tool ? .story:tool
    }
    private func shutter(){
        if lens.recording {lens.end();return}
        if countdown>0{capture?.cancel();countdown=0;return}
        guard !lens.busy else{return}
        capture=Task{@MainActor in
            countdown=delay
            while countdown>0 {
                do{try await Task.sleep(nanoseconds:1_000_000_000)}catch{return}
                countdown-=1
            }
            guard !Task.isCancelled else{return}
            if mode == .hands || mode == .boomerang {await lens.record(loop:mode == .boomerang)}
            else{lens.snap()}
        }
    }
    private func accept(_ img:UIImage){
        if mode != .layout {photo(img);return}
        let format=UIGraphicsImageRendererFormat()
        format.scale=1;format.opaque=true
        let cell=CGSize(width:540,height:960)
        let part=UIGraphicsImageRenderer(size:cell,format:format).image{_ in
            let factor=max(cell.width/img.size.width,cell.height/img.size.height)
            let w=img.size.width*factor,h=img.size.height*factor
            img.draw(in:CGRect(x:(cell.width-w)/2,y:(cell.height-h)/2,width:w,height:h))
        }
        shots.append(part)
        if shots.count==4{
            let output=UIGraphicsImageRenderer(size:CGSize(width:1080,height:1920),format:format).image{_ in
                for (i,frame) in shots.enumerated(){frame.draw(at:CGPoint(x:(i%2)*540,y:(i/2)*960))}
            }
            photo(output)
        }
    }
    private func option(_ icon:String,_ text:String,_ selected:Bool=false,_ action:@escaping ()->Void)->some View{
        Button(action:action){
            HStack(spacing:16){
                Group{if icon=="Aa"{Text("Aa").font(.system(size:22,weight:.medium))}else{Image(systemName:icon).font(.system(size:23))}}.frame(width:28)
                Text(text).font(.system(size:13,weight:.semibold))
            }.padding(.horizontal,10).frame(height:44).background(.black.opacity(selected ? 0.46:0),in:Capsule())
        }.shadow(color:.black.opacity(0.7),radius:3,y:1)
    }
    private var tools:some View{
        VStack(alignment:.leading,spacing:6){
            if shots.isEmpty{
                option("Aa","Create",false,create)
                option("infinity","Boomerang",mode == .boomerang){select(.boomerang)}
                option("square.split.2x2","Layout",mode == .layout){select(.layout)}
                option("stop.circle","Hands-free",mode == .hands){select(.hands)}
            }else{
                option("arrow.uturn.backward","Undo"){_ = shots.popLast()}
            }
        }.padding(.horizontal,10).frame(maxWidth:.infinity,alignment:right ? .trailing:.leading)
    }
    private var controls:some View {
        HStack {
            Button{capture?.cancel();close()}label:{Image(systemName:"xmark").frame(width:44,height:44)}.accessibilityLabel("Close")
            Spacer()
            if lens.supportsFlash && (mode == .story || mode == .layout){
                Button{lens.flash.toggle()}label:{Image(systemName:lens.flash ? "bolt.fill":"bolt.slash.fill").frame(width:44,height:44)}.accessibilityLabel("Flash").disabled(locked)
            }
            Spacer()
            Button{settings=true}label:{Image(systemName:"gearshape").frame(width:44,height:44)}.accessibilityLabel("Camera options").disabled(locked)
        }.font(.system(size:22)).padding(11).shadow(radius:3)
    }
    private var trigger:some View{
        Button(action:shutter){
            ZStack{
                Circle().strokeBorder(.white,lineWidth:4).frame(width:76,height:76)
                if lens.recording {RoundedRectangle(cornerRadius:7).fill(.red).frame(width:32,height:32)}
                else{Circle().fill(.white.opacity(0.78)).frame(width:64,height:64)}
                if lens.busy {ProgressView().tint(.black)}
            }.shadow(color:.black.opacity(0.22),radius:3)
        }.disabled(lens.busy || !lens.ready).accessibilityLabel(lens.recording ? "Stop":mode == .hands ? "Record video":"Capture")
    }
    @ViewBuilder private var backdrop:some View{
        if mode == .layout{
            GeometryReader{g in
                let w=g.size.width/2,h=g.size.height/2
                ForEach(0..<4,id:\.self){i in
                    ZStack{
                        if i<shots.count {Image(uiImage:shots[i]).resizable().scaledToFill()}
                        else if i==shots.count {StudioPreview(session:lens.session)}
                        else{Color(white:0.16)}
                    }.frame(width:w,height:h).clipped().border(.white.opacity(0.6),width:0.5)
                        .offset(x:CGFloat(i%2)*w,y:CGFloat(i/2)*h)
                }
            }
        }else{
            StudioPreview(session:lens.session)
            if grid{
                PathGrid().stroke(.white.opacity(0.55),lineWidth:0.6).allowsHitTesting(false)
            }
        }
    }
    var body:some View {
        VStack(spacing:0){
            ZStack{
                Color(white:0.1)
                backdrop
                LinearGradient(colors:[.black.opacity(0.28),.clear,.clear,.black.opacity(0.23)],startPoint:.top,endPoint:.bottom).allowsHitTesting(false)
                if lens.denied {
                    VStack(spacing:16){
                        Image(systemName:"camera").font(.largeTitle)
                        Text("Camera unavailable").font(.headline)
                        Text("Allow camera access in Settings or choose a photo or video below.").font(.subheadline).multilineTextAlignment(.center)
                        Button("Create with text",action:create).font(.headline).padding(12).background(.thinMaterial,in:Capsule())
                    }.padding(30)
                }else if !lens.ready {ProgressView().tint(.white)}
                else if !locked {tools}
                if countdown>0{Text("\(countdown)").font(.system(size:60,weight:.bold))}
                VStack {
                    controls
                    Spacer()
                    if lens.ready {
                        if mode != .story {
                            Text(lens.recording ? "Recording":mode == .layout ? "Layout · \(shots.count+1)/4":mode == .hands ? "Tap to record":"Boomerang")
                                .font(.subheadline.bold()).shadow(radius:2)
                        }
                        trigger.padding(.bottom,18)
                    }
                }
            }.clipShape(RoundedRectangle(cornerRadius:22,style:.continuous))
            .simultaneousGesture(DragGesture(minimumDistance:45).onEnded{drag in
                guard !locked,shots.isEmpty,abs(drag.translation.width)>abs(drag.translation.height)*1.5 else{return}
                tab=drag.translation.width<0 ? .reel:.post
            })
            HStack{
                PhotosPicker(selection:$library,matching:.any(of:[.images,.videos])){
                    Image(systemName:"photo.fill").font(.system(size:22)).frame(width:44,height:44)
                }.accessibilityLabel("Gallery").disabled(!shots.isEmpty)
                Spacer(minLength:0)
                StudioSwitcher(tab:$tab).disabled(!shots.isEmpty)
                Spacer(minLength:0)
                Button{lens.flip()}label:{Image(systemName:"arrow.triangle.2.circlepath").font(.system(size:22)).frame(width:44,height:44).background(.white.opacity(0.14),in:Circle())}.disabled(!lens.ready).accessibilityLabel("Flip camera")
            }.disabled(locked).padding(.horizontal,12).frame(height:78)
        }.foregroundStyle(.white).tint(.white).buttonStyle(.plain)
        .background(Color(red:0.055,green:0.065,blue:0.075).ignoresSafeArea())
        .task{await lens.open()}
        .onDisappear{capture?.cancel();lens.stop()}
        .onChange(of:phase){value in if value == .background {backgrounded=true;capture?.cancel();countdown=0;lens.stop()}else if value == .active && backgrounded {backgrounded=false;Task{await lens.open()}}}
        .onChange(of:library){if let item=$0{choose(item);library=nil}}
        .onChange(of:lens.still){if let value=$0{lens.still=nil;accept(value)}}
        .onChange(of:lens.video){if let url=$0{lens.video=nil;video(url)}}
        .confirmationDialog("Camera options",isPresented:$settings,titleVisibility:.visible){
            Button(grid ? "Hide grid":"Show grid"){grid.toggle()}
            Button(delay==0 ? "3 second timer":"Turn off timer"){delay=delay==0 ? 3:0}
            Button("Cancel",role:.cancel){}
        }
        .alert("Camera",isPresented:Binding(get:{lens.problem != nil},set:{if !$0{lens.problem=nil}})){Button("OK"){lens.problem=nil}}message:{Text(lens.problem ?? "")}
    }
}

struct PathGrid:Shape{
    func path(in r:CGRect)->Path{
        var p=Path()
        for i in 1...2{
            let x=r.width*CGFloat(i)/3,y=r.height*CGFloat(i)/3
            p.move(to:.init(x:x,y:0));p.addLine(to:.init(x:x,y:r.height))
            p.move(to:.init(x:0,y:y));p.addLine(to:.init(x:r.width,y:y))
        }
        return p
    }
}


private struct NewPhotoPost:View {
    @Binding var tab:StudioTab
    let close:()->Void
    @State private var selection:PhotosPickerItem?
    @State private var preview:UIImage?
    @State private var upload:ExportedStory?
    @State private var temp:URL?
    @State private var problem=false
    private func removePhoto(){
        if let temp{try? FileManager.default.removeItem(at:temp)}
        temp=nil
    }
    private func next(){
        guard let preview else{return}
        let url=StoryVideo.output("jpg")
        do{
            guard let data=preview.jpegData(compressionQuality:0.94) else{problem=true;return}
            try data.write(to:url,options:[.atomic,.completeFileProtection])
            temp=url;upload=ExportedStory(url:url)
        }catch{problem=true}
    }
    var body:some View {
        VStack(spacing:0){
            HStack{
                Button(action:close){Image(systemName:"xmark").font(.system(size:22)).frame(width:48,height:48)}.accessibilityLabel("Close")
                Spacer()
                Button("Next",action:next).foregroundColor(preview==nil ? .gray:.blue).disabled(preview==nil).padding(.trailing,14)
            }.overlay(Text("New post").font(.headline).allowsHitTesting(false))
            Color(white:0.08).aspectRatio(1,contentMode:.fit)
                .overlay{
                    if let preview{Image(uiImage:preview).resizable().scaledToFit()}
                    else if selection != nil{ProgressView()}
                    else{PhotosPicker(selection:$selection,matching:.images){Label("Choose photo",systemImage:"photo")}}
                }.clipped()
            HStack{
                PhotosPicker(selection:$selection,matching:.images){
                    HStack{Text("Recents").font(.headline);Image(systemName:"chevron.down").font(.caption)}
                }
                Spacer()
            }.padding(.horizontal,16).frame(height:47)
            if #available(iOS 17.0,*){
                PhotosPicker(selection:$selection,matching:.images){Text("Photos")}
                    .photosPickerStyle(.inline).photosPickerDisabledCapabilities(.selectionActions)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            }else{Spacer()}
            StudioSwitcher(tab:$tab).padding(.vertical,4)
        }.foregroundStyle(.white)
        .task(id:selection){
            preview=nil
            guard let item=selection else{return}
            let data=try? await item.loadTransferable(type:Data.self)
            guard !Task.isCancelled,item==selection else{return}
            if let data,let image=UIImage(data:data){preview=image}
            else{selection=nil;problem=true}
        }
        .alert("Couldn’t prepare this photo. Try another one.",isPresented:$problem){Button("OK"){}}
        .fullScreenCover(item:$upload,onDismiss:removePhoto){item in
            InstagramReelUpload(file:item.url,caption:"",photo:true)
        }
        .onDisappear{if upload==nil{removePhoto()}}
    }
}

// Live Producer owns the preview, authentication and final confirmation. Never press Go live.
private final class LiveProducer:NSObject,ObservableObject,WKNavigationDelegate {
    let web:WKWebView
    @Published var ready=false
    @Published var failed=false
    override init(){
        let config=WKWebViewConfiguration()
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.websiteDataStore = .default()
        web=WKWebView(frame:CGRect(x:0,y:0,width:1024,height:860),configuration:config)
        super.init()
        web.navigationDelegate=self;web.allowsLinkPreview=false
    }
    func webView(_ view:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void){
        guard let url=action.request.url,Route(url) == .page,url.host=="www.instagram.com",
              let root=url.path.split(separator:"/").first, [Route.creator,"live","live_producer","create","live_video","liveproducer"].contains(String(root)) else{decisionHandler(.cancel);return}
        decisionHandler(.allow)
    }
    static let locate = #"""
    if(location.origin!=='https://www.instagram.com')return '';
    const shown=n=>n.getClientRects().length && getComputedStyle(n).visibility!=='hidden';
    const text=n=>(n.getAttribute('aria-label')||n.querySelector('svg[aria-label]')?.getAttribute('aria-label')||n.innerText||'').trim();
    const dialog=[...document.querySelectorAll('[role=dialog],dialog[open]')].find(d=>shown(d)&&/live video|live producer|stream key|broadcast audience|add a title|שידור חי|וידאו בשידור חי/i.test(d.innerText||'')&&d.querySelector('input,form,textarea,[role=combobox]'));
    if(dialog||/^\/(live|live_producer|live_video|liveproducer)(\/|$)/.test(location.pathname)){
      if(dialog&&!document.querySelector('#qg-live')){
        const s=document.createElement('style');s.id='qg-live';s.textContent='[role=dialog]{max-height:95vh;overflow:auto}';document.head.append(s);
      }
      return 'ready';
    }
    if(location.pathname.replace(/\/+$/,'')!=='/'+owner)return '';
    const actions=[...document.querySelectorAll('button,[role=button],a[href],[role=menuitem]')].filter(n=>shown(n)&&!n.closest('article'));
    const live=actions.find(n=>/^(Live video|Live|שידור חי|וידאו בשידור חי)$/i.test(text(n))&&!n.closest('main header,section article')&&!n.querySelector('img,video'));
    if(live&&step==='menu'){live.click();return 'picked'}
    if(step==='initial'){
        const create=actions.find(n=>/^(Create|New post|יצירה|פוסט חדש)$/i.test(text(n))&&!n.closest('main'));
        if(create){create.click();return 'menu'}
    }
    return '';
    """#
    @MainActor func prepare()async{
        ready=false;failed=false
        guard let url=PersonalSurface.account(Route.creator) else{failed=true;return}
        web.load(URLRequest(url:url.appending(queryItems:[URLQueryItem(name:"hl",value:"en")])))
        var step="initial"
        for _ in 0..<32{
            do{try await Task.sleep(nanoseconds:300_000_000)}catch{return}
            guard !Task.isCancelled else{return}
            let response=try? await web.callAsyncJavaScript(Self.locate,arguments:["owner":Route.creator,"step":step],in:nil,contentWorld:.defaultClient) as? String
            guard !Task.isCancelled else{return}
            if response=="ready"{ready=true;return}
            if response=="menu" || response=="picked"{step=response!}
        }
        failed=true;web.stopLoading()
    }
}
struct LiveProducerPanel:View{
    let draft:LiveDraft
    let close:()->Void
    @StateObject private var producer=LiveProducer()
    @State private var request=0
    var body:some View{
        VStack(spacing:8){
            HStack{
                Button(action:close){Image(systemName:"xmark").frame(width:44,height:44)}.accessibilityLabel("Close")
                Spacer();Text("Live").font(.headline);Spacer();Color.clear.frame(width:44,height:44)
            }.padding(.horizontal,8)
            ZStack{
                WebSurface(web:producer.web).opacity(producer.ready ? 1:0.001)
                    .allowsHitTesting(producer.ready).accessibilityHidden(!producer.ready)
                if !producer.ready{
                    ScrollView{VStack(spacing:18){
                        Image(systemName:"dot.radiowaves.left.and.right").font(.system(size:48))
                        Text("Instagram Live Producer").font(.title3.bold())
                        if request==0{draft.review}
                        Text(producer.failed ? "Live Producer didn’t open for this account. Check your Instagram login and live access." : "This preview stays on your phone. Use streaming software for video. Set the title and audience again in Instagram before going live.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        if request>0 && !producer.failed{ProgressView("Checking live access…")}
                        else{Button(producer.failed ? "Try again":"Open Live Producer"){request+=1}.buttonStyle(.borderedProminent)}
                    }.padding(24)
                    .frame(maxWidth:.infinity)}
                }
            }

        }.foregroundStyle(.white).background(Color.black.ignoresSafeArea())
        .task(id:request){if request>0{await producer.prepare()}}
        .onDisappear{producer.web.stopLoading();producer.web.pauseAllMediaPlayback()}
    }
}
