import SwiftUI
import AVKit

private let reelBlue=Color(red:0.26,green:0.29,blue:0.98)

struct ReelReview:View {
    let file:URL
    let initial:UIImage?
    @Binding var caption:String
    @Binding var trial:Bool
    @Binding var options:ReelOptions
    var save:()->Void
    var web:()->Void
    var sent:()->Void
    @State private var cover:UIImage?
    @State private var connected=false
    @State private var sheet:Panel?
    @State private var linkAccepted=false
    @State private var disableTrial=false
    @State private var result:String?
    @State private var progress=""
    @State private var delivery:Task<Void,Never>?
    @State private var success=false
    @FocusState private var typing:Bool
    @Binding var sending:Bool
    enum Panel:String,Identifiable {case cover,peek,tag,audio,location,meta,more;var id:String{rawValue}}
    private func share(){
        guard !sending,!success else{return}
        guard let connection=MetaIdentity.read() else{sheet = .meta;return}
        progress="Checking account…";sending=true
        let mode=trial,settings=options,text=caption,source=file
        delivery=Task{@MainActor in
            let api=ReelDelivery(connection)
            defer{api.session.finishTasksAndInvalidate();sending=false;delivery=nil}
            do{
                try await api.send(file:source,trial:mode,caption:text,options:settings){progress=$0}
                success=true;result=mode ? "Instagram confirmed publication for the trial request. Check Trial reels in Instagram to verify its status.":"Instagram confirmed your reel."
            }catch{
                if !Task.isCancelled{result=(error as? ReelError)?.detail ?? "Connection interrupted. Check your internet and keep the draft."}
            }
        }
    }
    private func row(_ icon:String,_ title:String,_ value:String="",_ click:@escaping ()->Void)->some View{
        Button(action:click){
            HStack(spacing:11){
                Image(systemName:icon).frame(width:23)
                Text(title).lineLimit(1).layoutPriority(1)
                Spacer(minLength:4)
                Text(value).font(.system(size:14)).lineLimit(1).foregroundStyle(.secondary)
                Image(systemName:"chevron.right").font(.system(size:13)).foregroundStyle(.secondary)
            }.frame(minHeight:48).contentShape(Rectangle())
        }
    }
    private var card:some View{
        ZStack{
            Color(white:0.12)
            if let img=cover ?? initial{Image(uiImage:img).resizable().scaledToFill()}
            else{ProgressView().tint(.white)}
            VStack{
                HStack{Button("Preview"){sheet = .peek}.padding(.horizontal,10).padding(.vertical,6).background(.black.opacity(0.6),in:Capsule());Spacer()}
                Spacer()
                Button("Edit cover"){sheet = .cover}.padding(.horizontal,12).padding(.vertical,8).background(.black.opacity(0.68),in:Capsule())
            }.padding(9).foregroundStyle(.white).font(.system(size:13,weight:.semibold))
        }.frame(width:148,height:263).clipShape(RoundedRectangle(cornerRadius:22))
            .contentShape(Rectangle()).frame(maxWidth:.infinity).padding(.vertical,10)
    }
    private var trialRow:some View{
        HStack(alignment:.top,spacing:11){
            Image(systemName:"person.2.circle").frame(width:23,height:24)
            VStack(alignment:.leading,spacing:4){
                Text("Trial")
                Text("Your reel will be shown to non-followers first. You decide whether to share it with everyone later.").font(.system(size:13)).foregroundStyle(.secondary)
            }
            Spacer(minLength:0)
            Toggle("Trial",isOn:Binding(get:{trial},set:{v in if v{trial=true}else{disableTrial=true}})).labelsHidden().tint(reelBlue)
        }.padding(.vertical,10)
    }
    private var settings:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:0){
                card
                TextField("Add a caption…",text:$caption,axis:.vertical).focused($typing)
                    .lineLimit(3...8).font(.system(size:15)).padding(.vertical,12)
                    .onChange(of:caption){if $0.count>2200{caption=String($0.prefix(2200))}}
                HStack{
                    Button("#  Hashtags"){caption+=(caption.isEmpty ? "#":" #");typing=true}
                    Button("@  Mention"){caption+=(caption.isEmpty ? "@":" @");typing=true}
                    Spacer()
                    if typing{Button("Done"){typing=false}.foregroundStyle(reelBlue)}
                }.font(.system(size:12,weight:.semibold)).buttonStyle(.bordered).buttonBorderShape(.roundedRectangle(radius:8)).padding(.bottom,12)
                Divider()
                row("person.crop.square","Tag people",options.tags){sheet = .tag}
                row("mappin.and.ellipse","Add location",options.locationName){sheet = .location}
                row("music.note.square","Rename audio",options.audio.isEmpty ? "Original audio":options.audio){sheet = .audio}
                Divider().padding(.vertical,6)
                HStack{Image(systemName:"person.2");Text("Audience");Spacer();Text(trial ? "Non-followers first":"Everyone").foregroundStyle(.secondary).font(.system(size:14))}.frame(minHeight:44)
                trialRow
                if !trial{
                    Toggle(isOn:$options.feed){Label("Also share to feed",systemImage:"square.grid.3x3")}.tint(reelBlue).frame(minHeight:50)
                }
                row("ellipsis","More options"){sheet = .more}
                row("link","Meta",connected ? "@"+Route.creator:"Connect"){sheet = .meta}
                if trial{
                    Text("Share trial sends the video via a temporary public link on tmpfiles.org. Manual trial only.").font(.footnote).foregroundStyle(.secondary)
                }
            }.padding(.horizontal,16).padding(.bottom,16).font(.system(size:16))
        }.scrollDismissesKeyboard(.interactively)
    }
    private var actions:some View{
        HStack(spacing:10){
            Button(action:save){Text("Save draft").frame(maxWidth:.infinity,minHeight:44).background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:11))}
            Button{
                typing=false
                if !connected || (trial && !linkAccepted){sheet = .meta}else{share()}
            }label:{
                Text(!connected ? "Connect Meta":trial && !linkAccepted ? "Enable trials":trial ? "Share trial":"Share").frame(maxWidth:.infinity,minHeight:44).background(reelBlue,in:RoundedRectangle(cornerRadius:11)).foregroundStyle(.white)
            }
        }.font(.system(size:15,weight:.semibold)).padding(.horizontal,16).padding(.vertical,10).background(.regularMaterial)
    }
    @ViewBuilder private func panel(_ type:Panel)->some View{
        switch type{
        case .peek: ReelWatch(file:file)
        case .cover: ReelCover(file:file,start:options.coverMS,first:cover ?? initial){ms,img in options.coverMS=ms;cover=img}
        case .meta:ReelConnection()
        case .location:PlacePicker(options:$options)
        case .tag,.audio:ReelLabelEditor(tags:type == .tag,text:type == .tag ? $options.tags:$options.audio)
        case .more:
            NavigationStack{
                List{
                    Button("Manage Meta connection"){sheet = .meta}
                    if !trial{
                        Button("Open Instagram editor inside QuietGram"){
                            sheet=nil
                            DispatchQueue.main.asyncAfter(deadline:.now()+0.4){if !trial{web()}}
                        }
                        Text("In the Instagram editor, enter your caption and options again. Only the edited video is attached.").font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("No automatic sharing to Facebook, Threads or your story.").font(.footnote)
                }.navigationTitle("More options").navigationBarTitleDisplayMode(.inline)
                .toolbar{Button("Done"){sheet=nil}}
            }.presentationDetents([.medium])
        }
    }
    var body:some View{
        VStack(spacing:0){settings;actions}.disabled(sending || success)
            .onAppear{let auth=MetaIdentity.read();connected=auth != nil && !MetaIdentity.needsRenewal;linkAccepted=auth?.acceptedLink==true}
            .sheet(item:$sheet,onDismiss:{let auth=MetaIdentity.read();connected=auth != nil && !MetaIdentity.needsRenewal;linkAccepted=auth?.acceptedLink==true}){panel($0).environment(\.layoutDirection,.leftToRight)}
            .confirmationDialog("Switch to a regular reel?",isPresented:$disableTrial,titleVisibility:.visible){
                Button("Turn off Trial",role:.destructive){trial=false}
                Button("Keep Trial",role:.cancel){}
            }message:{Text("A regular reel can be shown to followers and appear on your profile.")}
            .alert(success ? "Shared":"Reel",isPresented:Binding(get:{result != nil},set:{if !$0{result=nil}})){
                Button("OK"){if success{sent()}}
            }message:{Text(result ?? "")}
            .overlay{
                if sending{
                    ZStack{
                        Color.black.opacity(0.22).ignoresSafeArea()
                        VStack(spacing:18){ProgressView();Text(progress).font(.headline)
                            if !progress.hasPrefix("Sharing"){
                                Button("Cancel"){delivery?.cancel()}.foregroundStyle(reelBlue)
                            }
                        }.padding(28).background(.regularMaterial,in:RoundedRectangle(cornerRadius:18))
                    }
                }
            }
    }
}

private struct ReelWatch:View{
    @Environment(\.dismiss) private var dismiss
    @State private var player:AVPlayer
    init(file:URL){_player=State(initialValue:AVPlayer(url:file))}
    var body:some View{
        VideoPlayer(player:player).background(Color.black.ignoresSafeArea()).overlay(alignment:.topLeading){
            Button{dismiss()}label:{Image(systemName:"xmark").padding().foregroundStyle(.white).background(.black.opacity(0.5),in:Circle())}.padding()
        }.onAppear{player.play()}.onDisappear{player.pause()}
    }
}
private struct ReelLabelEditor:View{
    @Environment(\.dismiss) private var dismiss
    let tags:Bool
    @Binding var text:String
    @State private var edit=""
    var body:some View{
        NavigationStack{
            Form{
                TextField(tags ? "@username, @username":"Original audio",text:$edit).autocorrectionDisabled().textInputAutocapitalization(.never)
                Text(tags ? "Enter up to 20 different public usernames, separated by commas.":"The name will be sent to Instagram when you share.").font(.footnote)
            }.navigationTitle(tags ? "Tag people":"Rename audio").navigationBarTitleDisplayMode(.inline)
            .toolbar{
                ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}}
                ToolbarItem(placement:.confirmationAction){Button("Done"){text=edit.trimmingCharacters(in:.whitespacesAndNewlines);dismiss()}}
            }.onAppear{edit=text}
        }.presentationDetents([.medium])
    }
}
private struct PlacePicker:View{
    @Environment(\.dismiss) private var dismiss
    @Binding var options:ReelOptions
    @State private var term=""
    @State private var places=[(String,String)]()
    @State private var note="Search for a city or venue."
    var body:some View{
        NavigationStack{
            List{
                if !options.locationName.isEmpty{Button("Remove location"){options.locationName="";options.locationID="";dismiss()}}
                if places.isEmpty{Text(note).foregroundStyle(.secondary)}
                ForEach(places.indices,id:\.self){i in
                    Button{options.locationID=places[i].0;options.locationName=places[i].1;dismiss()}label:{Label(places[i].1,systemImage:"mappin.and.ellipse")}
                }
            }.searchable(text:$term,prompt:"Search").navigationTitle("Locations").navigationBarTitleDisplayMode(.inline)
            .toolbar{Button("Close"){dismiss()}}
            .task(id:term){
                places=[]
                guard term.count>=2 else{note="Search for a city or venue.";return}
                guard let auth=MetaIdentity.read() else{note="Connect Meta before searching for locations.";return}
                note="Searching…"
                do{
                    try await Task.sleep(nanoseconds:400_000_000)
                    let api=ReelDelivery(auth);defer{api.session.finishTasksAndInvalidate()}
                    let hits=try await api.places(term)
                    try Task.checkCancellation();places=hits;note="No locations found."
                }catch{if !Task.isCancelled{note="Location search is unavailable with this Meta connection."}}
            }
        }
    }
}

private struct ReelCover:View{
    @Environment(\.dismiss) private var dismiss
    let file:URL
    let accept:(Int,UIImage)->Void
    @State private var frame:UIImage?
    @State private var strip=[UIImage]()
    @State private var ms:Double
    @State private var duration=1.0
    @State private var grid=false
    @State private var displayed = -1
    @State private var error=false
    init(file:URL,start:Int,first:UIImage?,accept:@escaping(Int,UIImage)->Void){
        self.file=file;self.accept=accept;_frame=State(initialValue:first);_ms=State(initialValue:Double(start))
    }
    var body:some View{
        VStack(spacing:16){
            HStack{
                Button{dismiss()}label:{Image(systemName:"xmark").frame(width:44,height:44)}
                Spacer();Text("Edit cover").font(.headline);Spacer()
                Button{if let frame{accept(displayed,frame);dismiss()}}label:{
                    Image(systemName:"checkmark").foregroundStyle(.white).frame(width:44,height:44).background(reelBlue,in:Circle())
                }.disabled(displayed != Int(ms) || frame==nil)
            }
            HStack{ForEach([false,true],id:\.self){isGrid in
                Button{grid=isGrid}label:{
                    Text(isGrid ? "Profile grid":"Cover").frame(maxWidth:.infinity,minHeight:42)
                    .overlay(alignment:.bottom){if grid==isGrid{Rectangle().frame(height:2)}}
                }
            }}.font(.subheadline).buttonStyle(.plain)
            Text(error ? "Can’t read this frame. Choose another.":"Select a cover image from your video.").font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Color.black.aspectRatio(grid ? 0.75:0.5625,contentMode:.fit).overlay{
                if let frame{Image(uiImage:frame).resizable().scaledToFill()}
            }.clipShape(RoundedRectangle(cornerRadius:18)).padding(.horizontal,44)
            Spacer()
            GeometryReader{g in
                let w=g.size.width/9
                HStack(spacing:0){
                    ForEach(0..<9,id:\.self){i in
                        Color.gray.opacity(0.2).frame(width:w,height:68).overlay{
                            if i<strip.count{Image(uiImage:strip[i]).resizable().scaledToFill()}
                        }.clipped()
                    }
                }.clipShape(RoundedRectangle(cornerRadius:7))
                .overlay(alignment:.leading){
                    RoundedRectangle(cornerRadius:7).stroke(.white,lineWidth:3).shadow(radius:2)
                        .frame(width:w,height:72).offset(x:max(0,g.size.width-w)*min(1,ms/duration))
                }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged{v in
                    ms=duration*min(1,max(0,(v.location.x-w/2)/max(1,g.size.width-w)))
                })
            }.frame(height:74)
            Slider(value:$ms,in:0...max(ms,duration)).accessibilityLabel("Cover time").tint(reelBlue)
        }.padding(16).task{
            guard let seconds=try? await StoryVideo.measure(file,audio:false) else{error=true;return}
            duration=max(1,seconds*1000-50);ms=min(ms,duration)
            let gen=AVAssetImageGenerator(asset:AVURLAsset(url:file))
            gen.appliesPreferredTrackTransform=true;gen.maximumSize=CGSize(width:110,height:190)
            for i in 0..<9{
                guard !Task.isCancelled else{return}
                if let img=try? await gen.image(at:StoryVideo.time(duration*Double(i)/8000)).image{strip.append(UIImage(cgImage:img))}
            }
        }.task(id:Int(ms)){
            do{
                try await Task.sleep(nanoseconds:55_000_000)
                let gen=AVAssetImageGenerator(asset:AVURLAsset(url:file))
                gen.appliesPreferredTrackTransform=true;gen.maximumSize=CGSize(width:540,height:960)
                gen.requestedTimeToleranceBefore = .zero;gen.requestedTimeToleranceAfter = .zero
                let time=Int(ms)
                let image=try await gen.image(at:CMTime(value:Int64(time),timescale:1000)).image
                try Task.checkCancellation();frame=UIImage(cgImage:image);displayed=time;error=false
            }catch{if !Task.isCancelled{self.error=true}}
        }
    }
}
