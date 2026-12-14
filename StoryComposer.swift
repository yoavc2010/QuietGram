import Photos
import SwiftUI
import PhotosUI
import WebKit
import UniformTypeIdentifiers
import AVKit
import ImageIO
import CoreImage

// Only installed for the short interval after an add-story gesture.
// For every other upload WebKit keeps using its usual file chooser.
final class StoryPanel: NSObject, WKUIDelegate {
    weak var owner: Browser?
    var allowMovies = false
    var until = Date.distantPast
    init(owner:Browser) { self.owner=owner }
    func arm(_ mode: String) {
        if mode != "prepare" { allowMovies = mode == "media" }
        until=Date().addingTimeInterval(3.5)
        DispatchQueue.main.asyncAfter(deadline:.now()+3.6) { [weak self] in
            guard let self, Date()>=self.until else { return }
            self.owner?.releasePanel()
        }
    }
    @available(iOS 18.4,*)
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        defer { owner?.releasePanel() }
        guard let owner, owner.web === webView, frame.isMainFrame, frame.securityOrigin.protocol == "https",
              frame.securityOrigin.host == webView.url?.host, StoryGate.permitted(webView.url),
              !parameters.allowsDirectories, Date()<until, owner.storyRequest == nil else {
            completionHandler(nil); return
        }
        #if DEBUG
        print("QuietGram story editor ready")
        #endif
        owner.storyRequest=StoryRequest(allowMovies:allowMovies, completion:completionHandler)
    }
}

final class StoryRequest: Identifiable {
    let id=UUID()
    let allowMovies: Bool
    let studio:Bool
    private var completion: (@MainActor ([URL]?) -> Void)?
    init(allowMovies:Bool,studio:Bool=false,completion:@escaping @MainActor ([URL]?) -> Void) {
        self.allowMovies=allowMovies
        self.studio=studio
        self.completion=completion
    }
    @MainActor func finish(_ url: URL?) {
        guard let callback=completion else {return}
        completion=nil
        callback(url.map{[$0]})
        if let url {
            DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+3600) {
                try? FileManager.default.removeItem(at:url)
            }
        }
    }
}

struct StoryMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { file in
            let ext = file.file.pathExtension.lowercased()
            let target=FileManager.default.temporaryDirectory.appendingPathComponent("qg-story-"+UUID().uuidString)
                .appendingPathExtension(["mp4","mov","m4v"].contains(ext) ? ext : "mov")
            try FileManager.default.copyItem(at:file.file,to:target)
            return StoryMovie(url:target)
        }
    }
}

struct Capture: UIViewControllerRepresentable {
    var videoOnly=false
    let movies: Bool
    let result: (UIImage?,URL?)->Void
    final class Coordinator:NSObject,UINavigationControllerDelegate,UIImagePickerControllerDelegate {
        let parent:Capture
        init(_ parent:Capture){self.parent=parent}
        func imagePickerControllerDidCancel(_ picker:UIImagePickerController){parent.result(nil,nil)}
        func imagePickerController(_ picker:UIImagePickerController,didFinishPickingMediaWithInfo info:[UIImagePickerController.InfoKey:Any]){
            parent.result(info[.originalImage] as? UIImage,info[.mediaURL] as? URL)
        }
    }
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeUIViewController(context:Context)->UIImagePickerController{
        let camera=UIImagePickerController()
        camera.sourceType = .camera
        camera.mediaTypes = videoOnly ? [UTType.movie.identifier] : movies ? [UTType.image.identifier,UTType.movie.identifier] : [UTType.image.identifier]
        if videoOnly {camera.cameraCaptureMode = .video;camera.videoMaximumDuration=180}
        camera.videoQuality = .typeHigh
        camera.delegate=context.coordinator
        return camera
    }
    func updateUIViewController(_ uiViewController:UIImagePickerController,context:Context){}
}

private enum StoryLook: String,CaseIterable,Identifiable {
    case normal="מקורי", vivid="חי", mono="שחור לבן",sunset="שקיעה", ice="קריר", film="פילם"
    var id:String{rawValue}
    var saturation:Double {
        switch self {case .mono:return 0;case .vivid:return 1.38;case .film:return 0.72;default:return 1}
    }
    var contrast:Double {
        switch self {case .mono:return 1.18;case .vivid:return 1.1;case .film:return 0.9;default:return 1}
    }
    var tint:Color {
        switch self {case .sunset:return Color.orange.opacity(0.23);case .ice:return Color.blue.opacity(0.2)
        case .film:return Color.yellow.opacity(0.12);default:return Color.clear}
    }
}
private struct LookModifier:ViewModifier {
    let look:StoryLook
    func body(content:Content)->some View {
        content.saturation(look.saturation).contrast(look.contrast)
            .overlay(look.tint.blendMode(.softLight)).compositingGroup()
    }
}
private struct Piece:Identifiable {
    var id=UUID()
    var text=""
    var photo:UIImage?
    var emoji=false
    var x:CGFloat=0.5
    var y:CGFloat=0.47
    var size:CGFloat=1
    var degrees:Double=0
    var color:Color = .white
    var plate=0
    var font=0
    var align=1
    var design:Font.Design { [.default,.rounded,.serif,.monospaced][font] }
    var alignment:TextAlignment { [.leading,.center,.trailing][align] }
}
private struct Stroke:Identifiable {
    let id=UUID()
    var points:[CGPoint]
    var ink:Color
    var thickness:CGFloat
    var glow:Bool
}
private struct Artwork {
    var pieces:[Piece]=[]
    var strokes:[Stroke]=[]
    var zoom:CGFloat=1
    var offset:CGSize = .zero
    var fill=false
    var look=StoryLook.normal
    var gradient=0
    var background: [Color] {
        switch gradient {
        case 1:return [Color(red:0.23,green:0.05,blue:0.65),.pink,.orange]
        case 2:return [.indigo,.blue,.cyan]
        case 3:return [.black,Color(white:0.16)]
        case 4:return [.pink,Color(red:1,green:0.73,blue:0.59)]
        case 5:return [.teal,Color(red:0.06,green:0.13,blue:0.2)]
        default:return [.black,.black]
        }
    }
}
private struct LayerView:View {
    let piece:Piece
    let w:CGFloat
    @ViewBuilder var body:some View {
        if let img=piece.photo {
            Image(uiImage:img).resizable().scaledToFit()
                .frame(maxWidth:w*0.5,maxHeight:w*0.72)
                .clipShape(RoundedRectangle(cornerRadius:piece.plate==0 ? w*0.032 : (piece.plate==1 ? 0:w*0.4)))
                .shadow(color:.black.opacity(0.2),radius:3,y:1)
        } else if piece.emoji {
            Text(piece.text).font(.system(size:w*0.21)).fixedSize()
        } else {
            Text(piece.text)
                .font(.system(size:w*0.073,weight:piece.font==2 ? .semibold:.bold,design:piece.design))
                .multilineTextAlignment(piece.alignment).foregroundStyle(piece.color)
                .frame(maxWidth:w*0.79).fixedSize(horizontal:false,vertical:true)
                .padding(.vertical,w*0.012).padding(.horizontal,w*0.026)
                .background(piece.plate==1 ? Color.black.opacity(0.82):piece.plate==2 ? .white:.clear,
                            in: RoundedRectangle(cornerRadius:w*0.018))
                .shadow(color:.black.opacity(piece.plate==0 ? 0.42:0),radius:w*0.007,y:1)
                .environment(\.layoutDirection,.rightToLeft)
        }
    }
}
private struct InkView:View {
    let stroke:Stroke
    let w:CGFloat
    var body:some View {
        Path { path in
            for (i,pt) in stroke.points.enumerated() {
                let point=CGPoint(x:pt.x*w,y:pt.y*w*16/9)
                if i==0 {path.move(to:point);path.addLine(to:CGPoint(x:point.x+0.01,y:point.y))}
                else {path.addLine(to:point)}
            }
        }.stroke(stroke.glow ? .white : stroke.ink,style:StrokeStyle(lineWidth:stroke.thickness*w,lineCap:.round,lineJoin:.round))
            .shadow(color:stroke.glow ? stroke.ink:.clear,radius:stroke.thickness*w)
            .shadow(color:stroke.glow ? stroke.ink:.clear,radius:stroke.thickness*w*1.4)
    }
}
private struct StoryCanvas:View {
    let art:Artwork
    let photo:UIImage?
    let w:CGFloat
    var transparent=false
    var drawing=false
    var stroke:Stroke?
    var onStroke:((CGPoint?,CGFloat)->Void)?
    var onUpdate:((Artwork)->Void)?
    var onEdit:((Piece)->Void)?
    @GestureState private var zoom:CGFloat=1
    @GestureState private var pan:CGSize = .zero
    @GestureState private var moving:UUID?
    @GestureState private var translation:CGSize = .zero
    var h:CGFloat {w*16/9}
    private func offset(_ delta:CGSize)->CGSize {
        CGSize(width:min(0.85,max(-0.85,art.offset.width+delta.width/max(1,w))),
               height:min(0.85,max(-0.85,art.offset.height+delta.height/max(1,h))))
    }
    private func moved(_ p:Piece,_ delta:CGSize)->Piece {
        var copy=p
        copy.x=min(0.96,max(0.04,p.x+delta.width/max(w,1)))
        copy.y=min(0.97,max(0.03,p.y+delta.height/max(h,1)))
        if abs(copy.x-0.5)<0.015 {copy.x=0.5}
        if abs(copy.y-0.5)<0.012 {copy.y=0.5}
        return copy
    }
    private func drag(_ p:Piece)->some Gesture {
        DragGesture(minimumDistance:3,coordinateSpace:.named("artboard"))
            .updating($moving){_,s,_ in s=p.id}
            .updating($translation){v,s,_ in s=v.translation}
            .onEnded {v in
                var next=art
                next.pieces.removeAll{$0.id==p.id}
                if !(v.location.y>h-76 && abs(v.location.x-w/2)<44) {next.pieces.append(moved(p,v.translation))}
                onUpdate?(next)
            }
    }
    private var backdrop:some View {
        ZStack {
            LinearGradient(colors:art.background,startPoint:.topLeading,endPoint:.bottomTrailing)
            if let photo {
                if art.gradient==0 {
                    Image(uiImage:photo).resizable().scaledToFill().frame(width:w,height:h).clipped()
                        .blur(radius:w*0.065,opaque:true).overlay(Color.black.opacity(0.26))
                }
                Image(uiImage:photo).resizable().aspectRatio(contentMode:art.fill ? .fill:.fit)
                    .frame(width:w,height:h).scaleEffect(min(5,max(0.45,art.zoom*zoom)))
                    .offset(x:w*offset(pan).width,y:h*offset(pan).height)
            }
        }.frame(width:w,height:h).clipped().modifier(LookModifier(look:art.look))
        .contentShape(Rectangle())
        .gesture(DragGesture().updating($pan){v,s,_ in s=v.translation}.onEnded{v in
            guard photo != nil else{return}
            var next=art;next.offset=offset(v.translation);onUpdate?(next)
        })
        .simultaneousGesture(MagnificationGesture().updating($zoom){v,s,_ in s=v}.onEnded{v in
            guard photo != nil else{return}
            var next=art;next.zoom=min(5,max(0.45,art.zoom*v));onUpdate?(next)
        })
        .onTapGesture(count:2){var next=art;next.zoom=1;next.offset = .zero;onUpdate?(next)}
    }
    private func pieceView(_ p:Piece)->some View {
        let current=moving==p.id ? moved(p,translation) : p
        return LayerView(piece:p,w:w).contentShape(Rectangle())
            .scaleEffect(p.size).rotationEffect(.degrees(p.degrees))
            .position(x:current.x*w,y:current.y*h)
            .gesture(drag(p)).onTapGesture{onEdit?(p)}
    }
    var body:some View {
        ZStack {
            if !transparent {backdrop}
            else {art.look.tint.allowsHitTesting(false)}
            ForEach(art.strokes){line in InkView(stroke:line,w:w).allowsHitTesting(false)}
            if let stroke { InkView(stroke:stroke,w:w).allowsHitTesting(false) }
            ForEach(art.pieces){piece in pieceView(piece)}
            if moving != nil {
                Image(systemName:"trash.fill").font(.system(size:21)).padding(14)
                    .background(.black.opacity(0.66),in:Circle()).position(x:w/2,y:h-42).allowsHitTesting(false)
            }
            if drawing {
                Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0)
                    .onChanged{v in onStroke?(v.location,w)}.onEnded{_ in onStroke?(nil,w)})
            }
        }.frame(width:w,height:h).clipped().coordinateSpace(name:"artboard")
            .environment(\.layoutDirection,.leftToRight)
    }
}
private let swatches:[Color]=[.white,.black,.red,.orange,.yellow,.green,.cyan,.blue,.purple,.pink]
private struct Palette:View {
    @Binding var value:Color
    var body:some View {
        ScrollView(.horizontal,showsIndicators:false){
            HStack(spacing:10){
                ColorPicker("צבע",selection:$value,supportsOpacity:false).labelsHidden()
                ForEach(swatches.indices,id:\.self){i in
                    Button {value=swatches[i]} label:{
                        Circle().fill(swatches[i]).frame(width:28,height:28)
                            .overlay(Circle().stroke(.white.opacity(0.76),lineWidth:1))
                            .padding(3).overlay(Circle().stroke(.white,lineWidth:value==swatches[i] ? 2:0))
                    }
                }
            }.padding(.horizontal,12).padding(.vertical,4)
        }
    }
}
private struct StoryTextEditor:View {
    @State var piece:Piece
    let existing:Bool
    let finish:(Piece?)->Void
    let cancel:()->Void
    @FocusState private var focused:Bool
    @State private var colors=false
    @State private var rotate=false
    private let names=["Modern","Classic","Serif","Typewriter"]
    private var fontStrip:some View{
        ScrollView(.horizontal,showsIndicators:false){
            HStack(spacing:6){
                ForEach(names.indices,id:\.self){i in
                    Button{piece.font=i}label:{
                        Text(names[i]).font(.system(size:15,weight:.bold,design:[Font.Design.default,.rounded,.serif,.monospaced][i]))
                            .padding(.horizontal,11).frame(height:35)
                            .background(piece.font==i ? Color.white:Color.black.opacity(0.24),in:RoundedRectangle(cornerRadius:8))
                            .foregroundStyle(piece.font==i ? Color.black:Color.white)
                    }
                }
            }.padding(.horizontal,12)
        }
    }
    private var choices:some View{
        HStack(spacing:2){
            Button("Aa"){colors=false;rotate=false}.font(.system(size:18,weight:.semibold)).frame(width:46,height:37)
                .background(.white.opacity(colors || rotate ? 0:0.23),in:RoundedRectangle(cornerRadius:8))
            Spacer()
            Button{colors.toggle();rotate=false}label:{
                Circle().fill(AngularGradient(colors:[.red,.pink,.purple,.blue,.cyan,.green,.yellow,.orange,.red],center:.center))
                    .frame(width:21,height:21).overlay(Circle().stroke(.white,lineWidth:1.7))
            }.accessibilityLabel("Colors")
            Spacer()
            Button{rotate.toggle();colors=false}label:{Image(systemName:"rotate.right")}.accessibilityLabel("Rotate text")
            Spacer()
            Button{piece.align=(piece.align+1)%3}label:{Image(systemName:["text.alignright","text.aligncenter","text.alignleft"][piece.align])}.accessibilityLabel("Alignment")
            Spacer()
            Button{
                piece.plate=(piece.plate+1)%3
                if piece.plate==2 && piece.color == .white {piece.color = .black}
                else if piece.plate != 2 && piece.color == .black {piece.color = .white}
            }label:{Image(systemName:piece.plate==0 ? "a.square":"a.square.fill")}.accessibilityLabel("Text background")
        }.font(.system(size:21)).padding(.horizontal,18).frame(height:46)
    }
    var body:some View{
        VStack(spacing:5){
            HStack{
                Button(action:cancel){Image(systemName:"xmark").frame(width:44,height:44)}.accessibilityLabel("Cancel")
                Spacer()
                if existing {Button{finish(nil)}label:{Image(systemName:"trash").frame(width:44,height:44)}}
                Button("Done"){finish(piece)}.font(.system(size:16,weight:.bold)).padding(.horizontal,12).frame(height:44)
                    .disabled(piece.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }.padding(.horizontal,5)
            GeometryReader{g in
                let h=min(178,max(60,g.size.height-8))
                ZStack{
                    TextField("",text:$piece.text,axis:.vertical)
                        .font(.system(size:27*piece.size,weight:.bold,design:piece.design))
                        .multilineTextAlignment(piece.alignment).lineLimit(1...4)
                        .foregroundStyle(piece.color).focused($focused).tint(.white)
                        .environment(\.layoutDirection,.rightToLeft)
                        .padding(5)
                        .background(piece.plate==1 ? Color.black.opacity(0.85):piece.plate==2 ? Color.white:Color.clear,in:RoundedRectangle(cornerRadius:8))
                        .padding(.horizontal,34)
                        .onChange(of:piece.text){if $0.count>110 {piece.text=String($0.prefix(110))}}
                    Slider(value:$piece.size,in:0.35...2).frame(width:h)
                        .rotationEffect(.degrees(-90)).position(x:12,y:g.size.height/2)
                        .accessibilityLabel("Text size")
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            if colors {Palette(value:$piece.color)}
            else if rotate {Slider(value:$piece.degrees,in:-180...180,step:1).padding(.horizontal)}
            else {fontStrip}
            choices
            HStack{
                Button{piece.text+=" @"}label:{Label("Mention",systemImage:"at")}
                Spacer()
                Button{piece.text+=" 📍 "}label:{Label("Location",systemImage:"mappin")}
            }.font(.system(size:13,weight:.medium)).padding(.horizontal,54).frame(height:45).background(.black.opacity(0.38))
        }.background(Color.black.opacity(0.65).ignoresSafeArea()).foregroundStyle(.white).tint(.white)
            .environment(\.layoutDirection,.leftToRight).preferredColorScheme(.dark)
            .onAppear{focused=true}
    }
}

private struct LayerEditor:View {
    @State var piece:Piece
    let existing:Bool
    let save:(Piece?)->Void
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        VStack(spacing:15) {
            HStack {
                Button("ביטול"){dismiss()}
                Spacer()
                if existing {Button(role:.destructive){save(nil);dismiss()} label:{Image(systemName:"trash")}}
                Spacer()
                Button("סיום"){save(piece);dismiss()}.font(.headline)
                    .disabled(piece.photo==nil && piece.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }.padding(.horizontal,18)
            Group {
                LayerView(piece:piece,w:135).frame(height:115).rotationEffect(.degrees(piece.degrees))
                if piece.photo != nil {Picker("מסגרת",selection:$piece.plate){Text("מעוגל").tag(0);Text("ישר").tag(1);Text("קפסולה").tag(2)}.pickerStyle(.segmented).padding(.horizontal)}
            }
            HStack {Image(systemName:"textformat.size"); Slider(value:$piece.size,in:0.35...2.0)}.padding(.horizontal)
            HStack {Image(systemName:"rotate.right");Slider(value:$piece.degrees,in:-180...180,step:1)}.padding(.horizontal)
            Spacer(minLength:0)
        }.padding(.top,18).preferredColorScheme(.dark).environment(\.layoutDirection,.rightToLeft)
        .presentationDetents([.large])
    }
}
private struct StoryThumb:View {
    let asset:PHAsset
    let width:CGFloat
    @State private var preview:UIImage?
    @State private var ticket:PHImageRequestID?
    var body:some View {
        ZStack(alignment:.bottomTrailing){
            Color(white:0.12)
            if let preview {Image(uiImage:preview).resizable().scaledToFill().frame(width:width,height:width*16/9).clipped()}
            if asset.mediaType == .video {
                Text(StoryCut.label(asset.duration.rounded())).font(.system(size:14,weight:.semibold))
                    .foregroundStyle(.white).shadow(radius:3).padding(8)
            }
        }.frame(width:width,height:width*16/9).clipped().contentShape(Rectangle())
        .onAppear{
            guard preview==nil else{return}
            let opts=PHImageRequestOptions()
            opts.deliveryMode = .opportunistic;opts.resizeMode = .fast;opts.isNetworkAccessAllowed=true
            ticket=PHImageManager.default().requestImage(for:asset,targetSize:CGSize(width:width*2,height:width*32/9),contentMode:.aspectFill,options:opts){image,_ in
                if let image {preview=image}
            }
        }
        .onDisappear{if let ticket {PHImageManager.default().cancelImageRequest(ticket)};ticket=nil;preview=nil}
    }
}

private struct StoryRecents:View {
    @Binding var selection:PhotosPickerItem?
    @Binding var collage:[PhotosPickerItem]
    let camera:()->Void
    let create:()->Void
    let music:()->Void
    let choose:(PHAsset)->Void
    @State private var access=PHPhotoLibrary.authorizationStatus(for:.readWrite)
    @State private var assets=[PHAsset]()
    @State private var group=0
    @State private var settings=false
    @State private var pending=true
    @Environment(\.scenePhase) private var phase
    private let names=["Recents","Videos","Photos"]
    private var permitted:Bool{access == .authorized || access == .limited}
    private func refresh()async{
        if phase != .active {return}
        var status=PHPhotoLibrary.authorizationStatus(for:.readWrite)
        if status == .notDetermined {status=await PHPhotoLibrary.requestAuthorization(for:.readWrite)}
        guard !Task.isCancelled else{return}
        access=status
        guard permitted else{assets=[];pending=false;return}
        let mode=group
        let found=await Task.detached(priority:.userInitiated){
            let opts=PHFetchOptions()
            opts.sortDescriptors=[NSSortDescriptor(key:"creationDate",ascending:false)]
            opts.fetchLimit=240
            let types=mode==0 ? [1,2]:(mode==1 ? [2]:[1])
            opts.predicate=NSPredicate(format:"mediaType IN %@",types)
            let result=PHAsset.fetchAssets(with:opts)
            return result.objects(at:IndexSet(integersIn:0..<result.count))
        }.value
        if !Task.isCancelled && group==mode {assets=found;pending=false}
    }
    private func tile(_ name:String,_ icon:String,_ colors:[Color])->some View{
        VStack(spacing:5){
            Image(systemName:icon).font(.system(size:27,weight:.bold))
                .foregroundStyle(LinearGradient(colors:colors,startPoint:.topLeading,endPoint:.bottomTrailing))
                .frame(height:36)
            Text(name).font(.system(size:12,weight:.medium))
        }.frame(maxWidth:.infinity).frame(height:84)
            .background(Color(white:0.12),in:RoundedRectangle(cornerRadius:9))
    }
    private var shortcuts:some View{
        HStack(spacing:7){
            Button(action:create){tile("Create","textformat",[.white,.pink,.orange])}
            Button(action:music){tile("Music","music.note.list",[.orange,.pink,.purple])}
            PhotosPicker(selection:$collage,maxSelectionCount:6,selectionBehavior:.ordered,matching:.images){
                tile("Collage","rectangle.3.group.fill",[.orange,.white,.purple])
            }
        }.buttonStyle(TouchStyle()).padding(.horizontal,16).padding(.top,4).padding(.bottom,12)
    }
    private var albums:some View {
        HStack{
            Menu {
                ForEach(names.indices,id:\.self){i in Button(names[i]){group=i}}
                Button("Photo access"){settings=true}
            }label:{
                HStack(spacing:5){Text(names[group]).font(.system(size:16,weight:.semibold));Image(systemName:"chevron.down").font(.system(size:11,weight:.bold))}
            }
            Spacer()
            PhotosPicker(selection:$selection,matching:.any(of:[.videos,.images])){
                Label("Select",systemImage:"square.on.square").font(.system(size:12,weight:.medium))
                    .padding(.horizontal,15).frame(height:31).background(Color(white:0.11),in:Capsule())
            }
        }.padding(.horizontal,16).frame(height:54).background(.black)
    }
    var body:some View{
        GeometryReader{geo in
            let w=max(1,(geo.size.width-4)/3)
            ScrollView{
                LazyVStack(spacing:0,pinnedViews:[.sectionHeaders]){
                    shortcuts
                    Section{
                        LazyVGrid(columns:Array(repeating:GridItem(.fixed(w),spacing:2),count:3),spacing:2){
                            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                                Button(action:camera){Image(systemName:"camera.fill").font(.system(size:23)).frame(width:w,height:w*16/9).background(Color(white:0.12))}.accessibilityLabel("Camera")
                            }
                            ForEach(assets,id:\.localIdentifier){asset in
                                Button{choose(asset)}label:{StoryThumb(asset:asset,width:w)}
                                    .accessibilityLabel(asset.mediaType == .video ? "Video":"Photo")
                            }
                        }.buttonStyle(.plain)
                        if pending {ProgressView().padding()}
                        else {
                            PhotosPicker(selection:$selection,matching:.any(of:[.videos,.images])){
                                Label("Choose from Photos",systemImage:"photo.on.rectangle").padding()
                            }
                        }
                    }header:{albums}
                }
            }
        }
        .task(id:"\(group)-\(phase)"){await refresh()}
        .sheet(isPresented:$settings){
            VStack(spacing:20){
                Text("Photo access").font(.headline)
                Text("אפשר לבחור תמונות וסרטונים ב־Select גם בלי לתת גישה לכל הגלריה.").multilineTextAlignment(.center)
                Button("Done"){settings=false}.buttonStyle(.bordered)
            }.padding().presentationDetents([.medium]).preferredColorScheme(.dark)
        }
    }
}

struct StoryComposer: View {
    let request: StoryRequest
    var galleryFirst=false
    var portrait:Data?=nil
    let done:(URL?)->Void
    @State private var collage=[PhotosPickerItem]()
    @State private var librarySource=false
    @State private var importID=UUID()
    @State private var expanded=false
    @State private var lastVolume=1.0
    @AppStorage("qg.story.muteNew") private var muteNew=false
    @State private var selection:PhotosPickerItem?
    @State private var extra:PhotosPickerItem?
    @State private var photo:UIImage?
    @State private var movie:URL?
    @State private var player:AVPlayer?
    @State private var camera=false
    @State private var error=false
    @State private var busy=false
    @State private var sent=false
    @State private var blank=false
    @State private var art=Artwork()
    @State private var back:[Artwork]=[]
    @State private var forward:[Artwork]=[]
    @State private var editing:Piece?
    @State private var linkSheet=false
    @State private var storyLink:URL?
    @State private var linkedPhoto:ExportedStory?
    @State private var nextSticker=""
    @State private var emojis=false
    @State private var filters=false
    @State private var drawing=false
    @State private var line:Stroke?
    @State private var ink:Color = .white
    @State private var pen:CGFloat=0.014
    @State private var neon=false
    @State private var saved=false
    @State private var saveFailed=false
    @State private var askReset=false
    @State private var clean=false
    @State private var cut=StoryCut()
    @State private var soundtrack=false
    @State private var rendered:ExportedStory?
    @State private var exporting=false
    @State private var exportTask:Task<Void,Never>?
    @State private var latestFile:URL?
    private var needsVideo:Bool { movie != nil || cut.music != nil }
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var preview:Bool {photo != nil || movie != nil || blank}
    private var filter:PHPickerFilter {.any(of:[.videos,.images])}
    private func update(_ next:Artwork){
        back.append(art)
        if back.count>22 {back.removeFirst()}
        forward.removeAll()
        art=next;saved=false
    }
    private func add(_ piece:Piece){
        var next=art;next.pieces.append(piece);update(next)
    }
    private func undo(){
        if let state=back.popLast(){forward.append(art);art=state;saved=false}
    }
    private func redo(){
        if let state=forward.popLast(){back.append(art);art=state;saved=false}
    }
    private func draw(_ point:CGPoint?,_ w:CGFloat){
        if let point, w>0 {
            if line==nil {line=Stroke(points:[],ink:ink,thickness:pen,glow:neon)}
            line?.points.append(.init(x:point.x/w,y:point.y/(w*16/9)))
        } else if let stroke=line {
            var next=art;next.strokes.append(stroke);line=nil;update(next)
        }
    }
    private func tool(_ name:String,_ label:String,_ action:@escaping ()->Void)->some View{
        Button(action:action){
            Image(systemName:name).font(.system(size:19,weight:.medium)).frame(width:44,height:44).contentShape(Circle())
        }.accessibilityLabel(label)
    }
    private func circle(_ name:String,_ label:String,_ run:@escaping ()->Void)->some View {
        Button(action:run){
            Group {
                if name=="Aa"{Text("Aa").font(.system(size:21,weight:.medium))}
                else{Image(systemName:name).font(.system(size:20,weight:.medium))}
            }.frame(width:43,height:43).background(.black.opacity(0.53),in:Circle())
                .overlay(alignment:.trailing){
                    if expanded && label != "Close" {
                        Text(label).font(.system(size:12,weight:.medium)).fixedSize()
                            .shadow(radius:3).offset(x:-51).allowsHitTesting(false)
                    }
                }
        }.frame(width:44,height:44).accessibilityLabel(label)
    }
    private var topBar:some View {
        HStack{
            tool("xmark","Close",close)
            Spacer()
            Text("Add to story").font(.system(size:16,weight:.bold))
            Spacer()
            Menu{
                Button("Create text story"){blank=true;art.gradient=1;editing=Piece()}
                PhotosPicker(selection:$selection,matching:filter){Text("Choose from Photos")}
                Toggle("Mute new videos",isOn:$muteNew)
            }label:{Image(systemName:"gearshape").font(.system(size:21)).frame(width:44,height:44)}
            .accessibilityLabel("Story settings")
        }.padding(.horizontal,11).frame(height:66)
    }
    private func audio(){player?.pause();soundtrack=true}
    private var moreMenu:some View{
        Menu{
            Button{player?.pause();linkSheet=true}label:{Label("Link",systemImage:"link")}
            PhotosPicker(selection:$extra,matching:.images){Label("Photo sticker",systemImage:"photo.on.rectangle")}
            Button(action:undo){Label("Undo",systemImage:"arrow.uturn.backward")}.disabled(back.isEmpty)
            Button(action:redo){Label("Redo",systemImage:"arrow.uturn.forward")}.disabled(forward.isEmpty)
            if movie==nil {
                Button{var next=art;next.gradient=art.gradient==5 ? (blank ? 1:0):art.gradient+1;update(next)}label:{Label("Background",systemImage:"circle.lefthalf.filled")}
            }
            if photo != nil || movie != nil {
                Button{
                    if movie != nil {cut.fill.toggle()}
                    else{var next=art;next.fill.toggle();next.offset = .zero;next.zoom=1;update(next)}
                }label:{Label("Fit / fill",systemImage:"arrow.up.left.and.arrow.down.right")}
            }
            if movie != nil {Button(action:audio){Label("Trim video",systemImage:"scissors")}}
            Button{clean=true;expanded=false;filters=false}label:{Label("Hide tools",systemImage:"eye")}
        }label:{
            HStack(spacing:8){
                Text("More").font(.system(size:12,weight:.medium)).shadow(radius:3)
                Image(systemName:"ellipsis").font(.system(size:20)).frame(width:43,height:43).background(.black.opacity(0.53),in:Circle())
            }
        }
    }
    private var toolbar:some View {
        VStack(alignment:.trailing,spacing:7){
            circle("Aa","Text"){editing=Piece()}
            circle("face.smiling","Stickers"){emojis=true}
            circle("music.note","Audio",audio)
            circle("sparkles","Effects"){filters.toggle()}
            if movie != nil {
                circle(cut.original>0 ? "speaker.wave.2":"speaker.slash","Sound"){
                    if cut.original>0 {lastVolume=cut.original;cut.original=0}else{cut.original=lastVolume}
                    player?.volume=Float(cut.original)
                }
            }
            if expanded{
                circle("at","Mention"){editing=Piece(text:"@",plate:1)}
                circle("scribble","Draw"){drawing=true;filters=false;expanded=false}
                moreMenu
            }
            Button{withAnimation(reduce ? nil:.easeOut(duration:0.16)){expanded.toggle()}}label:{
                Image(systemName:expanded ? "chevron.up":"chevron.down").font(.system(size:13,weight:.semibold))
                    .frame(width:43,height:28).background(.black.opacity(0.53),in:Capsule()).frame(height:38)
            }.accessibilityLabel(expanded ? "Collapse tools":"More tools")
        }
    }
    private var filterBar:some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:10){
                ForEach(movie == nil ? StoryLook.allCases : [.normal,.sunset,.ice,.film]){look in
                    Button {
                        var next=art;next.look=look;update(next);filters=false
                    } label:{
                        VStack(spacing:4){
                            Group {
                                if let photo {Image(uiImage:photo).resizable().scaledToFill()}
                                else {LinearGradient(colors:art.background,startPoint:.top,endPoint:.bottom)}
                            }.frame(width:49,height:54).clipped().modifier(LookModifier(look:look))
                                .clipShape(RoundedRectangle(cornerRadius:10))
                                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(.white,lineWidth:art.look==look ? 2:0))
                            Text(look.rawValue).font(.caption2)
                        }
                    }
                }
            }.padding(10)
        }.background(.black.opacity(0.75),in:RoundedRectangle(cornerRadius:16)).padding(7)
    }
    private var penBar:some View {
        VStack(spacing:0){
            HStack {
                Button("סיום"){drawing=false}.font(.headline)
                Slider(value:$pen,in:0.004...0.055)
                tool(neon ? "sparkles":"pencil.tip","מברשת ניאון"){neon.toggle()}
            }.padding(.horizontal)
            Palette(value:$ink)
        }.padding(.vertical,4).background(.black.opacity(0.75),in:RoundedRectangle(cornerRadius:16)).padding(6)
    }
    private var shownArtwork:Artwork {
        guard let piece=editing,piece.photo==nil,!piece.emoji else{return art}
        var shown=art;shown.pieces.removeAll{$0.id==piece.id};return shown
    }
    private var editor:some View {
        GeometryReader {proxy in
            let w=min(proxy.size.width,proxy.size.height*9/16)
            ZStack{
                if let player {
                    ReelPlayback(player:player,fill:cut.fill).frame(width:w,height:w*16/9).clipped()
                        .onTapGesture{if player.timeControlStatus == .playing {player.pause()} else {player.play()}}
                }
                StoryCanvas(art:shownArtwork,photo:photo,w:w,transparent:movie != nil,drawing:drawing,stroke:line,onStroke:draw,onUpdate:update,onEdit:{editing=$0})
                    .environment(\.dynamicTypeSize,.large).allowsHitTesting(!clean)
                if clean {Color.clear.contentShape(Rectangle()).onTapGesture{clean=false}}
            }.frame(width:w,height:w*16/9)
            .overlay(alignment:.topLeading){
                if !clean && editing==nil {
                    HStack(spacing:6){
                        circle("xmark","Close"){
                            if drawing{drawing=false}
                            else if back.isEmpty && art.pieces.isEmpty && cut.music==nil && storyLink==nil && ((selection != nil || librarySource) && cut.start==0 && !blank) {reset()}
                            else {askReset=true}
                        }
                        if drawing {tool("arrow.uturn.backward","Undo",undo)}
                    }.padding(12)
                }
            }
            .overlay(alignment:.topTrailing){
                if !clean && !drawing && editing==nil {
                    toolbar.scaleEffect(min(1,max(0.72,(w*16/9-55)/456)),anchor:.topTrailing).padding(12)
                }
            }
            .overlay(alignment:.bottomLeading){
                if drawing {penBar}
                else if filters && !clean {filterBar}
                else if !clean && editing==nil {
                    HStack(spacing:12){
                        Button("Add a caption…"){editing=Piece(y:0.86,size:0.72,plate:1)}
                        if storyLink != nil {Button{linkSheet=true}label:{Image(systemName:"link.circle.fill")}}
                        if let song=cut.music {Button(action:audio){Label(song.title,systemImage:"music.note").lineLimit(1)}}
                    }.font(.system(size:13,weight:.medium)).shadow(radius:3).padding(.horizontal,20).padding(.bottom,18)
                }
            }.clipShape(RoundedRectangle(cornerRadius:19,style:.continuous))
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
    private var sendBar:some View{
        HStack(spacing:7){
            Button(action:confirm){
                HStack(spacing:8){
                    Group{
                        if let portrait,let face=UIImage(data:portrait){Image(uiImage:face).resizable().scaledToFill()}
                        else{Image(systemName:"person.crop.circle.fill").resizable()}
                    }.frame(width:24,height:24).clipShape(Circle())
                    Text("Your stories")
                }.frame(maxWidth:.infinity).frame(height:44).background(Color(white:0.16),in:Capsule())
            }.accessibilityHint("Review before sharing")
            Button{if needsVideo {prepareVideo()}else{saveToPhotos()}}label:{
                HStack(spacing:8){
                    Image(systemName:saved ? "checkmark":"arrow.down").font(.system(size:13,weight:.bold)).frame(width:23,height:23).background(.green,in:Circle())
                    Text(needsVideo ? "Preview":saved ? "Saved":"Save")
                }.frame(maxWidth:.infinity).frame(height:44).background(Color(white:0.16),in:Capsule())
            }.disabled(saved && !needsVideo)
            Button(action:confirm){
                Image(systemName:"arrow.right").font(.system(size:23,weight:.semibold)).frame(width:44,height:44)
                    .background(Color(red:0.25,green:0.29,blue:1),in:Circle())
            }.accessibilityLabel("Continue to review")
        }.font(.system(size:13,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.75)
            .padding(.horizontal,10).frame(height:72)
    }
    private var library:some View {
        StoryRecents(selection:$selection,collage:$collage,camera:{camera=true},create:{
            blank=true;art.gradient=1;editing=Piece()
        },music:{blank=true;art.gradient=2;soundtrack=true},choose:importAsset)
    }
    @MainActor private func importAsset(_ asset:PHAsset) {
        guard !busy else{return}
        busy=true
        let ticket=UUID()
        importID=ticket;librarySource=true
        if asset.mediaType == .video {
            let opts=PHVideoRequestOptions()
            opts.deliveryMode = .highQualityFormat;opts.isNetworkAccessAllowed=true
            PHImageManager.default().requestAVAsset(forVideo:asset,options:opts){source,_,_ in
                let file=StoryVideo.output("mov")
                Task {
                    do {
                        guard let source else{throw MovieProblem.source}
                        if let movie=source as? AVURLAsset, movie.url.isFileURL {
                            try FileManager.default.copyItem(at:movie.url,to:file)
                        }else{
                            guard let session=AVAssetExportSession(asset:source,presetName:AVAssetExportPresetHighestQuality) else{throw MovieProblem.source}
                            session.outputURL=file;session.outputFileType = .mov
                            await session.export()
                            guard session.status == .completed else{throw MovieProblem.source}
                        }
                        await MainActor.run {
                            guard importID==ticket else{try? FileManager.default.removeItem(at:file);return}
                            busy=false;setMovie(file)
                        }
                    }catch{
                        try? FileManager.default.removeItem(at:file)
                        await MainActor.run {if importID==ticket {busy=false;self.error=true}}
                    }
                }
            }
        }else{
            let opts=PHImageRequestOptions()
            opts.isNetworkAccessAllowed=true;opts.deliveryMode = .highQualityFormat
            PHImageManager.default().requestImage(for:asset,targetSize:CGSize(width:2560,height:2560),contentMode:.aspectFit,options:opts){image,info in
                if info?[PHImageResultIsDegradedKey] as? Bool == true {return}
                DispatchQueue.main.async {
                    guard importID==ticket else{return}
                    busy=false
                    if let image {photo=image}else{error=true}
                }
            }
        }
    }
    @MainActor private func makeCollage()async{
        let items=collage
        guard !items.isEmpty else{return}
        librarySource=true;busy=true
        defer{busy=false;collage=[]}
        var photos=[UIImage]()
        for item in items {
            guard let data=try? await item.loadTransferable(type:Data.self),
                  let source=CGImageSourceCreateWithData(data as CFData,nil),
                  let cg=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1600] as CFDictionary)
            else{error=true;return}
            if Task.isCancelled{return}
            photos.append(UIImage(cgImage:cg))
        }
        let format=UIGraphicsImageRendererFormat();format.scale=1
        let rows=photos.count<=2 ? photos.count:(photos.count+1)/2
        let height=1920/CGFloat(rows)
        photo=UIGraphicsImageRenderer(size:CGSize(width:1080,height:1920),format:format).image{ctx in
            for (i,image) in photos.enumerated(){
                let row=photos.count<=2 ? i:i/2
                let wide=photos.count<=2 || (i==photos.count-1 && photos.count%2==1)
                let box=CGRect(x:wide ? 0:CGFloat(i%2)*540,y:CGFloat(row)*height,width:wide ? 1080:540,height:height)
                let scale=max(box.width/image.size.width,box.height/image.size.height)
                let w=image.size.width*scale,h=image.size.height*scale
                ctx.cgContext.saveGState();ctx.cgContext.clip(to:box)
                image.draw(in:CGRect(x:box.midX-w/2,y:box.midY-h/2,width:w,height:h))
                ctx.cgContext.restoreGState()
            }
        }
    }
    private func sticker(_ label:String,_ symbol:String,_ action:@escaping ()->Void)->some View {
        Button{action();emojis=false} label:{
            Label(label,systemImage:symbol).font(.subheadline.bold()).frame(maxWidth:.infinity,minHeight:46)
                .background(.white.opacity(0.12),in:RoundedRectangle(cornerRadius:13))
        }.buttonStyle(.plain)
    }
    private struct StickerPress:ButtonStyle {
        @Environment(\.accessibilityReduceMotion) private var reduce
        func makeBody(configuration:Configuration)->some View {
            configuration.label
                .scaleEffect(!reduce && configuration.isPressed ? 1.18:1)
                .animation(reduce ? nil:.spring(response:0.2,dampingFraction:0.76),value:configuration.isPressed)
        }
    }
    private var stickerSheet:some View {
        VStack(spacing:18){
            Text("מדבקות").font(.headline)
            ScrollView {
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:10){
                    sticker("קישור או QR","link"){nextSticker="link"}
                    sticker("שעה","clock"){add(Piece(text:Date().formatted(date:.omitted,time:.shortened),plate:1,font:3))}
                    sticker("תאריך","calendar"){add(Piece(text:Date().formatted(date:.abbreviated,time:.omitted),color:.black,plate:2,font:1))}
                    sticker("שם מקום","mappin.and.ellipse"){nextSticker="📍 "}
                    sticker("שם שיר","music.note"){nextSticker="♫ " + (cut.music?.title ?? "")}
                    sticker("כיתוב אירוע","ticket"){nextSticker="🎟️ "}
                }
                Text("הכיתובים יופיעו כחלק מהתמונה או הסרטון").font(.caption).foregroundStyle(.secondary).padding(.bottom)
                LazyVGrid(columns:[GridItem(.adaptive(minimum:46),spacing:8)],spacing:10) {
                    ForEach(Array("❤️🔥😂😍🥹😎✨🥳👏🙌🎧🎶🎤🪩🎵💜🤍🖤💙🫶⭐️💫🌟⚡️💥💯👑🔊🤩😉🌈🦋🍒🌴☀️🎈🎂🎁🥇🏆🕺💃🎹🎷🥁🎸🎛️🎚️🎬🎼🪄🎙️🧑‍🎤🎉🎊🫶🏽🫂").map(String.init),id:\.self){emoji in
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            add(Piece(text:emoji,emoji:true));emojis=false
                        } label:{
                            Text(emoji).font(.system(size:35)).fixedSize().frame(width:46,height:48).contentShape(Rectangle())
                        }.buttonStyle(StickerPress())
                    }
                }
            }
        }.padding().presentationDetents([.medium,.large]).preferredColorScheme(.dark)
    }
    @ViewBuilder private var contents:some View {
        if request.studio && !galleryFirst && !preview {
            StudioCamera(close:close,create:{blank=true;art.gradient=1;editing=Piece()},
                         choose:{selection=$0},photo:{photo=$0},video:setMovie)
                .overlay{if busy{ProgressView().tint(.white)}}
                .disabled(busy)
        }else{
            regularContents
        }
    }
    private func applyLayer(_ item:Piece?,replacing piece:Piece){
        var next=art
        next.pieces.removeAll{$0.id==piece.id}
        if let item {next.pieces.append(item)}
        update(next)
    }
    private var regularContents:some View {
        VStack(spacing:0) {
            if preview {editor;sendBar.opacity(editing==nil ? 1:0)}
            else {topBar;library}
        }.foregroundStyle(.white).tint(.white).background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark).environment(\.layoutDirection,.leftToRight)
        .animation(reduce ? nil:.easeOut(duration:0.18),value:preview)
        .ignoresSafeArea(.keyboard)
        .overlay{
            if let piece=editing,piece.photo==nil,!piece.emoji {
                StoryTextEditor(piece:piece,existing:art.pieces.contains{$0.id==piece.id},finish:{item in
                    applyLayer(item,replacing:piece);editing=nil
                },cancel:{editing=nil}).id(piece.id)
            }
        }
        .overlay {
            if busy {
                ZStack {
                    Color.black.opacity(0.78).ignoresSafeArea()
                    VStack(spacing:16){
                        ProgressView().tint(.white)
                        if exporting {
                            Text("מכין את הסרטון…").foregroundStyle(.white)
                            Button("ביטול"){exportTask?.cancel()}.buttonStyle(.bordered)
                        }
                    }
                }
            }
        }
    }
    var body:some View {
        contents
        .task(id:collage){if !collage.isEmpty{await makeCollage()}}
        .onReceive(NotificationCenter.default.publisher(for:.AVPlayerItemDidPlayToEndTime)){note in
            guard let item=note.object as? AVPlayerItem,item===player?.currentItem,!soundtrack,!busy,rendered==nil else{return}
            player?.seek(to:StoryVideo.time(cut.start));player?.play()
        }
        .task(id:selection){if let selection {await load(selection)}}
        .task(id:extra){if let extra {await loadSticker(extra)}}
        .sheet(item:Binding(get:{editing.flatMap{$0.photo != nil || $0.emoji ? $0:nil}},set:{editing=$0})){piece in
            LayerEditor(piece:piece,existing:art.pieces.contains{$0.id==piece.id}) {item in
                applyLayer(item,replacing:piece)
            }
        }
        .sheet(isPresented:$emojis,onDismiss:{
            if nextSticker=="link" {linkSheet=true}
            else if !nextSticker.isEmpty {editing=Piece(text:nextSticker,plate:1)}
            nextSticker=""
        }){stickerSheet}
        .sheet(isPresented:$linkSheet,onDismiss:{player?.play()}){StoryLinkSheet(link:$storyLink){qr in add(Piece(photo:qr,size:0.85,plate:1))}}
        .fullScreenCover(item:$linkedPhoto,onDismiss:{
            if let latestFile {try? FileManager.default.removeItem(at:latestFile)}
            latestFile=nil
        }){item in ProfessionalView(upload:item.url,link:storyLink).tint(.blue)}
        .sheet(isPresented:$soundtrack,onDismiss:{
            player?.volume=Float(cut.original)
            player?.seek(to:StoryVideo.time(cut.start))
            player?.currentItem?.forwardPlaybackEndTime=StoryVideo.time(cut.start+cut.length);player?.play()
        }){SoundEditor(cut:$cut,movie:movie)}
        .fullScreenCover(item:$rendered,onDismiss:{
            if !sent,let latestFile {try? FileManager.default.removeItem(at:latestFile)}
            latestFile=nil
        }){ item in
            MovieReview(output:item,direct:request.allowMovies && storyLink==nil,link:storyLink){ url in
                sent=true;discardMovie();done(url)
            }
        }
        .confirmationDialog("לצאת מהעריכה?",isPresented:$askReset,titleVisibility:.visible){
            Button("בחירה מחדש",role:.destructive){reset()}
            Button("סגירת הסטורי",role:.destructive){close()}
            Button("המשך עריכה",role:.cancel){}
        }
        .alert("לא ניתן לשמור בתמונות",isPresented:$saveFailed){Button("אישור",role:.cancel){}}
        .fullScreenCover(isPresented:$camera) {
            Capture(movies:true){image,url in
                if let url {
                    do {
                        let dest=FileManager.default.temporaryDirectory.appendingPathComponent("qg-story-"+UUID().uuidString+".mov")
                        try FileManager.default.copyItem(at:url,to:dest)
                        setMovie(dest)
                    } catch {self.error=true}
                } else if let image {photo=image}
                camera=false
            }.ignoresSafeArea()
        }
        .alert("לא ניתן להכין את הקובץ",isPresented:$error){Button("אישור",role:.cancel){}}
        .onDisappear {player?.pause()}
    }
    private func discardMovie(){
        if let movie {try? FileManager.default.removeItem(at:movie)}
        if let file=cut.music?.file {try? FileManager.default.removeItem(at:file)}
        cut=StoryCut()
    }
    private func reset(){
        librarySource=false;expanded=false;lastVolume=1;player?.pause();player=nil;discardMovie();movie=nil;photo=nil;selection=nil;extra=nil;blank=false
        storyLink=nil;art=Artwork();back=[];forward=[];drawing=false;line=nil;filters=false;saved=false;clean=false
    }
    private func close(){importID=UUID();player?.pause();discardMovie();done(nil)}
    private func setMovie(_ url:URL){
        movie=url;player=AVPlayer(url:url)
        Task { @MainActor in
            do {
                let seconds=try await StoryVideo.measure(url,audio:false)
                guard movie==url else{return}
                cut.setMovie(seconds);cut.fill=true;cut.original=muteNew ? 0:1;player?.volume=Float(cut.original);player?.play()
                player?.currentItem?.forwardPlaybackEndTime=StoryVideo.time(cut.length)
            } catch { if movie==url {reset();self.error=true} }
        }
    }
    @MainActor private func prepareVideo(){
        guard !busy,!sent else{return}
        if movie != nil && cut.movieSeconds==0 {error=true;return}
        player?.pause()
        busy=true;exporting=true
        let still=movie == nil ? render()?.cgImage:nil
        var overlay:CGImage?
        if movie != nil && (art.look != .normal || !art.pieces.isEmpty || !art.strokes.isEmpty) {
            let renderer=ImageRenderer(content:StoryCanvas(art:art,photo:nil,w:360,transparent:true)
                .environment(\.colorScheme,.dark).environment(\.dynamicTypeSize,.large))
            renderer.scale=3
            guard let glass=renderer.cgImage else{busy=false;exporting=false;error=true;return}
            overlay=glass
        }
        let source=movie,settings=cut
        exportTask=Task { @MainActor in
            defer{exporting=false;busy=false;exportTask=nil}
            do {
                let result=try await StoryVideo.export(movie:source,photo:still,cut:settings,overlay:overlay)
                if Task.isCancelled {try? FileManager.default.removeItem(at:result);return}
                latestFile=result
                rendered=ExportedStory(url:result)
            } catch {if !Task.isCancelled {self.error=true}}
        }
    }
    @MainActor private func load(_ item:PhotosPickerItem) async {
        busy=true
        defer{busy=false}
        do {
            if item.supportedContentTypes.contains(where:{$0.conforms(to:.movie)}) {
                guard let result=try await item.loadTransferable(type:StoryMovie.self) else {throw CocoaError(.fileReadCorruptFile)}
                if Task.isCancelled {try? FileManager.default.removeItem(at:result.url);return}
                setMovie(result.url)
            } else {
                guard let data=try await item.loadTransferable(type:Data.self), !Task.isCancelled,
                      let source=CGImageSourceCreateWithData(data as CFData,nil),
                      let image=CGImageSourceCreateThumbnailAtIndex(source,0,[
                        kCGImageSourceCreateThumbnailFromImageAlways:true,
                        kCGImageSourceCreateThumbnailWithTransform:true,
                        kCGImageSourceThumbnailMaxPixelSize:2560] as CFDictionary) else {throw CocoaError(.fileReadCorruptFile)}
                photo=UIImage(cgImage:image)
            }
        } catch {if !Task.isCancelled {self.error=true;selection=nil}}
    }
    @MainActor private func loadSticker(_ item:PhotosPickerItem) async {
        busy=true
        defer{busy=false;extra=nil}
        do {
            guard let data=try await item.loadTransferable(type:Data.self), !Task.isCancelled,
                  let source=CGImageSourceCreateWithData(data as CFData,nil),
                  let cg=CGImageSourceCreateThumbnailAtIndex(source,0,[
                    kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceCreateThumbnailWithTransform:true,
                    kCGImageSourceThumbnailMaxPixelSize:1280] as CFDictionary) else {throw CocoaError(.fileReadCorruptFile)}
            add(Piece(photo:UIImage(cgImage:cg)))
        }catch{if !Task.isCancelled {self.error=true}}
    }
    @MainActor private func render()->UIImage? {
        Self.render(art,photo:photo)
    }
    @MainActor private static func render(_ art:Artwork,photo:UIImage?)->UIImage? {
        let renderer=ImageRenderer(content:StoryCanvas(art:art,photo:photo,w:360)
            .environment(\.colorScheme,.dark).environment(\.dynamicTypeSize,.large))
        renderer.scale=3
        renderer.isOpaque=true
        return renderer.uiImage
    }
    #if DEBUG
    @MainActor static func checkExport() {
        let key="quietgram.export.checked.1.9"
        guard !UserDefaults.standard.bool(forKey:key) else {return}
        var sample=Artwork()
        sample.gradient=1
        sample.pieces=[Piece(text:"סטורי",plate:1),Piece(text:"⭐️",emoji:true,x:0.2,y:0.28)]
        let test=URL(string:"https://example.org/quietgram")!
        guard let qr=StoryLinkSheet.code(test) else{return}
        sample.pieces.append(Piece(photo:qr,y:0.76,size:0.75,plate:1))
        sample.strokes=[Stroke(points:[CGPoint(x:0.2,y:0.7),CGPoint(x:0.8,y:0.8)],ink:.cyan,thickness:0.02,glow:true)]
        guard let output=render(sample,photo:nil),let jpeg=output.jpegData(compressionQuality:0.94),
              let decoded=UIImage(data:jpeg)?.cgImage,decoded.width==1080,decoded.height==1920 else {
            print("QuietGram story export failed");return
        }
        let detector=CIDetector(ofType:CIDetectorTypeQRCode,context:nil,options:[CIDetectorAccuracy:CIDetectorAccuracyHigh])
        let codes=detector?.features(in:CIImage(cgImage:decoded)) as? [CIQRCodeFeature]
        print("QuietGram QR test",codes?.first?.messageString==test.absoluteString)
        UserDefaults.standard.set(true,forKey:key)
        print("QuietGram story export verified 1080x1920")
    }
    #endif
    @MainActor private func saveToPhotos(){
        guard !busy,let result=render() else{return}
        busy=true
        Task { @MainActor in
            defer{busy=false}
            let status=await PHPhotoLibrary.requestAuthorization(for:.addOnly)
            guard status == .authorized || status == .limited else{saveFailed=true;return}
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from:result)
                }
                saved=true
            } catch {saveFailed=true}
        }
    }
    @MainActor private func confirm(){
        guard !sent,!busy else {return}
        if needsVideo {prepareVideo();return}
        guard let jpg=render()?.jpegData(compressionQuality:0.94) else {error=true;return}
        let url=FileManager.default.temporaryDirectory.appendingPathComponent("qg-story-"+UUID().uuidString+".jpg")
        do {try jpg.write(to:url,options:[.atomic,.completeFileProtection])
            if storyLink != nil || request.studio {latestFile=url;linkedPhoto=ExportedStory(url:url)}
            else {sent=true;done(url)}
        }
        catch {self.error=true}
    }
}

private struct StoryLinkSheet:View {
    @Binding var link:URL?
    var insert:(UIImage)->Void
    @State private var draft=""
    @State private var trouble=false
    @Environment(\.dismiss) private var dismiss
    private var destination:URL? {StoryDestination.valid(draft)}
    static func code(_ url:URL)->UIImage? {
        guard let encoder=CIFilter(name:"CIQRCodeGenerator") else{return nil}
        encoder.setValue(Data(url.absoluteString.utf8),forKey:"inputMessage")
        encoder.setValue("M",forKey:"inputCorrectionLevel")
        guard let qr=encoder.outputImage else{return nil}
        let border=qr.extent.insetBy(dx:-4,dy:-4)
        let image=qr.composited(over:CIImage(color:.white).cropped(to:border))
            .transformed(by:.init(scaleX:8,y:8))
        guard let cg=CIContext().createCGImage(image,from:image.extent) else{return nil}
        return UIImage(cgImage:cg)
    }
    var body:some View {
        NavigationStack {
            Form {
                Section("כתובת הקישור") {
                    TextField("https://example.com",text:$draft)
                        .environment(\.layoutDirection,.leftToRight).keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if let host=destination?.host {Label(host,systemImage:"checkmark.circle").foregroundStyle(.green)}
                    else if !draft.isEmpty {Text("הזן כתובת אתר תקינה עם HTTPS").foregroundStyle(.orange)}
                }
                Section {
                    Button {
                        guard let destination else{return}
                        link=destination;dismiss()
                    } label:{Label("הכנת קישור ל־Meta",systemImage:"link")}
                    .disabled(destination==nil)
                } footer:{Text("בשלב הפרסום בתוך QuietGram צריך להוסיף מדבקת קישור ב־Meta. היא תהיה לחיצה רק אם האפשרות זמינה בחשבון ובחרת בה.")}
                Section {
                    Button {
                        guard let destination,let qr=Self.code(destination) else{trouble=true;return}
                        insert(qr);dismiss()
                    } label:{Label("הוספת קוד QR לסטורי",systemImage:"qrcode")}
                    .disabled(destination==nil)
                    if trouble {Text("לא ניתן ליצור קוד. נסה כתובת קצרה יותר.")}
                } footer:{Text("מדבקה שניתן להזיז, להגדיל ולסרוק. הקוד עצמו אינו לחיץ.")}
                if link != nil {
                    Button("הסרת הקישור שהוכן ל־Meta",role:.destructive){link=nil;dismiss()}
                }
            }.navigationTitle("קישור לסטורי").navigationBarTitleDisplayMode(.inline)
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("ביטול"){dismiss()}}}
        }.environment(\.layoutDirection,.rightToLeft).preferredColorScheme(.dark)
            .onAppear{draft=link?.absoluteString ?? ""}
    }
}
