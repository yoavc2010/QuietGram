import SwiftUI
import Photos
import UserNotifications

private let liveBlue=Color(red:0.25,green:0.29,blue:0.97)
private let ink=Color(red:0.055,green:0.065,blue:0.075)

extension LiveDraft {
    var review:some View {
        VStack(spacing:10){
            if !title.isEmpty{copyRow(title)}
            if let linkURL{copyRow(linkURL)}
            Label(audience.rawValue,systemImage:audience.symbol)
            if linkURL != nil{Text("Copy your link to use where supported. It won’t be published automatically.").font(.footnote).foregroundStyle(.secondary)}
        }.multilineTextAlignment(.center)
    }
    private func copyRow(_ text:String)->some View {
        Button{UIPasteboard.general.string=text}label:{
            Label(text,systemImage:"doc.on.doc").lineLimit(2).font(.subheadline).padding(10).background(.white.opacity(0.1),in:Capsule())
        }.accessibilityLabel("Copy "+text)
    }
}
private enum LivePage:Int,Identifiable {
    case links,plans,settings,producer,people
    var id:Int{rawValue}
}
struct LiveSetup:View {
    @Binding var tab:StudioTab
    let close:()->Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduce
    @StateObject private var lens=StudioLens()
    @State private var draft=LiveDraft()
    @State private var page:LivePage?
    @State private var audience=false
    @State private var effect=0
    @State private var labels=true
    @State private var editing=false
    @State private var restricted=false
    @State private var help=false
    @AppStorage("camera.right") private var right=false
    @AppStorage("camera.liveGrid") private var grid=false
    @AppStorage("camera.liveLabels") private var retainLabels=false
    @AppStorage("camera.favouriteEffects") private var saved=0
    private var active:Bool {phase == .active && page==nil}
    private var look:LiveLook {LiveLook.all[effect]}
    private var motion:Animation? {reduce ? nil:.spring(response:0.37,dampingFraction:0.88)}
    var body:some View {
        GeometryReader{geo in
            let w=geo.size.width, h=geo.size.height
            let height=min(w*16/9,max(1,h-54))
            let panel=min(448,h*0.66)
            let scale=audience ? min(0.46,max(0.12,(h-panel-12)/height)):1
            VStack(spacing:0){
                ZStack{
                    preview
                    if !audience{
                        header.frame(maxHeight:.infinity,alignment:.top)
                        tools
                        bottom.frame(maxHeight:.infinity,alignment:.bottom)
                    }
                }.frame(width:w,height:height).clipped()
                .clipShape(RoundedRectangle(cornerRadius:22,style:.continuous))
                .scaleEffect(scale,anchor:.top)
                if !audience{footer.frame(height:max(54,h-height))}
            }.frame(width:w,height:h,alignment:.top)
            .accessibilityHidden(audience)
            .overlay(alignment:.bottom){
                if audience{
                    Color.clear.contentShape(Rectangle()).onTapGesture{audience=false}
                    audiencePanel.frame(height:panel).padding(.horizontal,8)
                        .transition(.move(edge:.bottom).combined(with:.opacity))
                }
            }.animation(motion,value:audience)
        }.background(ink.ignoresSafeArea()).foregroundStyle(.white).buttonStyle(.plain)
        .task(id:active){if active{await lens.open()}else{lens.stop()}}
        .onDisappear{lens.stop()}
        .task(id:retainLabels){
            guard !retainLabels else{return}
            do{try await Task.sleep(nanoseconds:5_000_000_000)}catch{return}
            withAnimation(.easeOut(duration:0.25)){labels=false}
        }
        .fullScreenCover(item:$page){item in
            Group{
                switch item {
                case .links:LiveLinks(draft:$draft)
                case .plans:LivePlans(draft:$draft)
                case .settings:LiveSettings()
                case .producer:LiveProducerPanel(draft:draft,close:{page=nil})
                case .people:LivePeople(draft:$draft)
                }
            }.preferredColorScheme(item == .producer ? .dark:.light)
            .environment(\.layoutDirection,.leftToRight)
        }
        .sheet(isPresented:$editing){LiveTitle(draft:$draft).presentationDetents([.height(168)]).preferredColorScheme(.dark)}
        .alert("Preview only",isPresented:$restricted){
            Button("Choose audience"){audience=true}
            Button("Cancel",role:.cancel){}
        }message:{Text("QuietGram can’t guarantee this audience in Live Producer. No video has been sent.")}
        .alert("Audience",isPresented:$help){Button("OK"){}}
        message:{Text("Audience choices are local to this preview. No invitations or notifications are sent. Only Everyone can continue to Live Producer.")}
    }
    private var preview:some View {
        ZStack{
            StudioPreview(session:lens.session)
                .saturation(look.color).contrast(look.contrast).brightness(look.light)
                .hueRotation(.degrees(look.hue))
            if grid && !audience{
                PathGrid().stroke(.white.opacity(0.55),lineWidth:0.6).allowsHitTesting(false)
            }
            LinearGradient(colors:[.black.opacity(0.15),.clear,.clear,.black.opacity(0.12)],startPoint:.top,endPoint:.bottom)
            if lens.denied{
                VStack(spacing:8){
                    Image(systemName:"camera").font(.title)
                    Text("Camera unavailable").font(.subheadline.bold())
                    Button("Settings"){openAppSettings()}.font(.subheadline).padding(10).background(.thinMaterial,in:Capsule())
                }.padding(.bottom,148)
            }else if !lens.ready{ProgressView().tint(.white)}
        }.contentShape(Rectangle()).onTapGesture(count:2){lens.flip()}
        .gesture(DragGesture(minimumDistance:40).onEnded{g in
            guard !audience,abs(g.translation.width)>abs(g.translation.height) else{return}
            if effect>0 || g.translation.width<0{step(g.translation.width)}else{tab = .reel}
        })
    }
    private var header:some View{
        ZStack{
            HStack{
                Button(action:close){Image(systemName:"xmark").font(.system(size:22,weight:.light)).frame(width:44,height:44)}.accessibilityLabel("Close")
                Spacer()
                Button{page = .settings}label:{Image(systemName:"gearshape").font(.system(size:25,weight:.semibold)).frame(width:44,height:44)}.accessibilityLabel("Camera settings")
            }
            Button{audience=true}label:{
                HStack(spacing:4){
                    Image(systemName:draft.audience.symbol).font(.system(size:10,weight:.bold))
                    Text("Share with ")+Text(draft.audience.rawValue).bold()
                    Image(systemName:"chevron.down").font(.system(size:10,weight:.bold))
                }.font(.system(size:12)).frame(height:44)
            }
        }.padding(12).shadow(color:.black.opacity(0.32),radius:3)
    }
    private var tools:some View {
        VStack(alignment:right ? .trailing:.leading,spacing:6){
            tool("link","Links",.links)
            tool("calendar","Schedule",.plans)
        }.padding(.horizontal,12).offset(y:28)
            .frame(maxWidth:.infinity,alignment:right ? .trailing:.leading)
    }
    private func tool(_ symbol:String,_ name:String,_ target:LivePage)->some View{
        Button{page=target}label:{
            HStack(spacing:10){
                Image(systemName:symbol).font(.system(size:22,weight:.medium)).frame(width:44,height:44)
                if labels || retainLabels{
                    VStack(alignment:.leading,spacing:2){
                        if target == .links{Text(draft.linkURL==nil ? "NEW":"✓").font(.system(size:7,weight:.bold)).padding(2).background(.white.opacity(0.3),in:RoundedRectangle(cornerRadius:3))}
                        Text(name).font(.system(size:13,weight:.semibold))
                    }
                }
            }.environment(\.layoutDirection,right ? .rightToLeft:.leftToRight).shadow(color:.black.opacity(0.55),radius:3)
        }.accessibilityLabel(name)
    }
    private var bottom:some View {
        VStack(spacing:0){
            Button{editing=true}label:{
                Text(draft.title.isEmpty ? "Add a title…":draft.title).font(.system(size:22)).lineLimit(1)
                    .foregroundStyle(.white.opacity(draft.title.isEmpty ? 0.75:1)).shadow(radius:3).padding(.horizontal,22).frame(height:44)
            }
            ZStack{
                ForEach(LiveLook.all.indices,id:\.self){i in
                    let delta=i-effect, distance=abs(delta)
                    if distance<=3{
                        let size:CGFloat=distance==0 ? 64:(distance==1 ? 48:34)
                        Button{
                            if i != effect{effect=i}
                            else if draft.allowsProducer{page = .producer}
                            else{restricted=true}
                        }label:{
                            LiveSwatch(index:i).frame(width:size,height:size).clipShape(Circle())
                                .shadow(color:.black.opacity(0.3),radius:3)
                                .frame(minWidth:44,minHeight:44).contentShape(Circle())
                        }.offset(x:CGFloat(delta.signum()) * (distance==0 ? 0:CGFloat(92+70*(distance-1))))
                        .accessibilityLabel(i==effect ? "Review Live setup":LiveLook.all[i].name)
                    }
                }
                Circle().stroke(.white,lineWidth:4).frame(width:72,height:72).shadow(radius:2).allowsHitTesting(false)
            }.animation(motion,value:effect)
            .frame(maxWidth:.infinity).frame(height:78).contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance:15).onEnded{step($0.translation.width)})
            .accessibilityAdjustableAction{step($0 == .increment ? -70:70)}
        }.padding(.bottom,18)
    }
    private func step(_ dx:CGFloat){
        guard abs(dx)>14 else{return}
        let count=max(1,Int((abs(dx)/76).rounded()))
        effect=min(LiveLook.all.count-1,max(0,effect+(dx<0 ? count : -count)))
    }
    private var footer:some View {
        ZStack{
            if effect==0{
                HStack(spacing:13){
                    ForEach([StudioTab.story,.reel,.live],id:\.self){item in
                        Button{tab=item}label:{
                            Text(item.rawValue).tracking(1).font(.system(size:13,weight:item == .live ? .semibold:.regular))
                                .foregroundStyle(.white.opacity(item == .live ? 1:0.46)).frame(height:44)
                        }
                    }
                }.offset(x:-56)
            }else{
                HStack{
                    Button{saved ^= (1<<effect)}label:{Image(systemName:saved & (1<<effect) == 0 ? "bookmark":"bookmark.fill").frame(width:44,height:44)}.accessibilityLabel("Bookmark effect")
                    Spacer();Text(look.name).font(.system(size:12,weight:.semibold)).lineLimit(1);Spacer()
                    Button{effect=0}label:{Image(systemName:"xmark.circle").frame(width:44,height:44)}.accessibilityLabel("Remove effect")
                }.frame(height:50).background(.white.opacity(0.14),in:Capsule()).padding(.horizontal,65)
            }
            HStack{
                Spacer()
                Button{lens.flip()}label:{Image(systemName:"arrow.triangle.2.circlepath").font(.system(size:21,weight:.semibold)).frame(width:44,height:44).background(.white.opacity(0.14),in:Circle())}
                    .disabled(!lens.ready || lens.busy).accessibilityLabel("Flip camera")
            }.padding(.horizontal,11)
        }
    }
    private var audiencePanel:some View {
        VStack(spacing:0){
            Capsule().fill(.secondary).frame(width:32,height:2).padding(.top,14)
            Text("Audience").font(.headline).padding(.vertical,18)
            Divider()
            ScrollView{
                VStack(alignment:.leading,spacing:0){
                    Text("Who would you like to share your live with?").font(.system(size:16,weight:.bold)).padding(.vertical,24)
                    ForEach(LiveAudience.allCases,id:\.self){choice in
                        HStack{
                            Button{draft.audience=choice;audience=false}label:{
                                Image(systemName:choice.symbol).font(.system(size:20)).frame(width:48,height:48)
                                    .background(choice == .friends ? Color.green:Color.white.opacity(0.05),in:Circle())
                            }.accessibilityLabel(choice.rawValue)
                            VStack(alignment:.leading,spacing:1){
                                Button(choice.rawValue){draft.audience=choice;audience=false}.font(.system(size:14,weight:.medium))
                                if choice == .friends{
                                    Button(draft.people.isEmpty ? "Add people  ›":"\(draft.people.count) selected  ›"){page = .people}.font(.system(size:13)).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button{draft.audience=choice;audience=false}label:{LiveRadio(checked:choice==draft.audience).frame(height:48)}.accessibilityLabel(choice.rawValue)
                        }.padding(.vertical,6).contentShape(Rectangle())
                        if choice == .friends{
                            Button{help=true}label:{
                                HStack(spacing:12){
                                    Image(systemName:"info.circle").font(.title3)
                                    Text("Only a preview. Your Close Friends won’t be notified. ")+Text("How it works.").foregroundColor(.indigo)
                                }.font(.system(size:13)).multilineTextAlignment(.leading).padding(14).frame(maxWidth:.infinity,alignment:.leading).background(.white.opacity(0.065),in:RoundedRectangle(cornerRadius:9))
                            }.padding(.vertical,8)
                        }
                    }
                }.padding(.horizontal,18)
            }
        }.background(Color(white:0.105),in:RoundedRectangle(cornerRadius:32,style:.continuous))
        .gesture(DragGesture(minimumDistance:30).onEnded{if $0.translation.height>45{audience=false}})
    }
}
private struct LiveLook{
    let name:String
    var color=1.0,contrast=1.0,light=0.0,hue=0.0
    static let all:[Self]=[
        .init(name:"Original"),.init(name:"More Color ✨",color:1.5,contrast:1.08,light:0.03),
        .init(name:"Cinema",color:0.72,contrast:1.22,light:-0.025,hue:5),
        .init(name:"Crisp",color:1.15,contrast:1.2),.init(name:"Cool",color:1.14,hue:16),
        .init(name:"Blush",color:1.1,light:0.06,hue:-12),.init(name:"Mono",color:0,contrast:1.1),
        .init(name:"Golden",color:1.17,light:0.025,hue:8),.init(name:"Fade",color:0.62,contrast:0.85,light:0.02)
    ]
}
private struct LiveSwatch:View{
    let index:Int
    var body:some View{
        GeometryReader{g in
            let d=g.size.width
            ZStack{
                switch index{
                case 0:
                    Circle().fill(index==0 && d>50 ? Color(white:0.8):Color.white)
                    Image(systemName:"dot.radiowaves.left.and.right").font(.system(size:d*0.4,weight:.bold)).foregroundStyle(.black)
                case 1:
                    LinearGradient(stops:[.init(color:.blue,location:0),.init(color:.cyan,location:0.48),.init(color:.teal,location:0.51),.init(color:.mint,location:0.7),.init(color:.yellow.opacity(0.86),location:0.75),.init(color:.white,location:1)],startPoint:.top,endPoint:.bottom)
                    Image(systemName:"leaf.fill").font(.system(size:d*0.52)).foregroundStyle(.green).position(x:d*0.8,y:d*0.22)
                case 2:
                    RadialGradient(colors:[.black,.indigo,.black,.gray,.black],center:.center,startRadius:0,endRadius:d/2)
                    Circle().fill(.cyan.opacity(0.6)).frame(width:d*0.12,height:d*0.12).offset(x:-d*0.12,y:-d*0.1)
                case 3:
                    Color.black;Text("HD").foregroundStyle(.yellow).font(.system(size:d*0.35,weight:.black))
                default:
                    let tint:[Color]=[.blue,.pink,.gray,.orange,.purple]
                    LinearGradient(colors:[.black,tint[index-4],.white],startPoint:.topLeading,endPoint:.bottomTrailing)
                    Image(systemName:"sparkles").font(.system(size:d*0.42))
                }
            }.frame(width:d,height:d).overlay(Circle().strokeBorder(.white.opacity(0.3)))
        }
    }
}
private struct LiveRadio:View{
    let checked:Bool
    var body:some View{
        ZStack{
            Circle().strokeBorder(lineWidth:2).opacity(checked ? 1:0.55)
            if checked{Circle().padding(4)}
        }.frame(width:24,height:24).accessibilityAddTraits(checked ? .isSelected:[])
    }
}
private struct LiveTitle:View{
    @Binding var draft:LiveDraft
    @State private var title=""
    @FocusState private var typing:Bool
    @Environment(\.dismiss) private var dismiss
    private func save(){draft.title=title.trimmingCharacters(in:.whitespacesAndNewlines);dismiss()}
    var body:some View{
        VStack(spacing:18){
            HStack{Button("Cancel"){dismiss()};Spacer();Text("Title").bold();Spacer();Button("Done"){save()}.bold()}
            TextField("Add a title…",text:$title).font(.title3).focused($typing).submitLabel(.done).onSubmit(save)
                .padding().background(.white.opacity(0.08),in:RoundedRectangle(cornerRadius:14))
        }.padding().onAppear{title=draft.title;typing=true}.presentationDragIndicator(.visible)
    }
}
private struct LiveHeader:View {
    var name:String
    var left:String?="xmark"
    var right:String?=nil
    var back:()->Void
    var action:()->Void={}
    private func icon(_ image:String,_ click:@escaping ()->Void)->some View{
        Button(action:click){
            Image(systemName:image).font(.system(size:22,weight:.light))
                .foregroundStyle(image=="checkmark" ? .white:.black)
                .frame(width:45,height:45).background(image=="checkmark" ? liveBlue:Color(white:0.98),in:Circle())
                .overlay(Circle().strokeBorder(.black.opacity(0.08),lineWidth:0.6))
        }.accessibilityLabel(["xmark":"Close","checkmark":"Done","chevron.left":"Back","plus":"Add"][image] ?? image)
    }
    var body:some View{
        ZStack{
            Text(name).font(.system(size:16,weight:.bold))
            HStack{if let left{icon(left,back)};Spacer();if let right{icon(right,action)}}
        }.padding(.horizontal,16).frame(height:56)
    }
}
private struct LiveCTA:View {
    let text:String
    let enabled:Bool
    let action:()->Void
    var body:some View{
        VStack(spacing:10){
            Divider()
            Button(action:action){
                Text(text).font(.system(size:14,weight:.semibold)).foregroundStyle(.white)
                    .frame(maxWidth:.infinity).frame(height:43).background(liveBlue,in:RoundedRectangle(cornerRadius:12))
            }.disabled(!enabled).opacity(enabled ? 1:0.42).padding(.horizontal,16)
        }.padding(.bottom,9)
    }
}
private struct LiveLinks:View{
    @Binding var draft:LiveDraft
    @Environment(\.dismiss) var dismiss
    @State private var selection:LiveLink?
    @State private var entry=""
    @FocusState private var focused:Bool
    var body:some View{
        VStack(spacing:0){
            LiveHeader(name:"Links",left:"chevron.left",right:"xmark",back:{dismiss()},action:{dismiss()})
            ScrollView{
                VStack(alignment:.leading,spacing:0){
                    Text("Prepare a link for your live video. Copy it from the review screen to share it yourself.").font(.system(size:14)).foregroundStyle(.secondary).padding(.vertical,16)
                    ForEach(LiveLink.allCases,id:\.self){kind in
                        Button{
                            selection=kind;entry=draft.link==kind ? draft.value:"";focused=kind != .off
                        }label:{
                            HStack(spacing:12){
                                Image(systemName:kind.symbol).font(.system(size:21)).frame(width:24)
                                VStack(alignment:.leading,spacing:3){
                                    Text(kind.rawValue).font(.system(size:16))
                                    if !kind.hint.isEmpty{Text(kind.hint).font(.system(size:14)).foregroundStyle(.secondary)}
                                }
                                Spacer();LiveRadio(checked:selection==kind)
                            }.frame(height:60).contentShape(Rectangle())
                        }
                        if selection==kind && kind != .off{
                            TextField(kind == .web ? "https://…":"+972…",text:$entry)
                                .keyboardType(kind == .web ? .URL:.phonePad).focused($focused)
                                .textInputAutocapitalization(.never).autocorrectionDisabled().padding(12)
                                .background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:12))
                                .onSubmit{focused=false}
                            if !entry.isEmpty && kind.normalize(entry)==nil{
                                Text(kind == .web ? "Enter a valid website address.":"Include the country code.").font(.footnote).foregroundStyle(.red).padding(.vertical,4)
                            }
                        }
                    }
                }.padding(.horizontal,16)
            }.scrollDismissesKeyboard(.interactively)
            LiveCTA(text:"Confirm",enabled:selection?.normalize(entry) != nil){
                draft.link=selection;draft.value=selection == .off ? "":entry;dismiss()
            }
        }.buttonStyle(.plain).onAppear{selection=draft.link;entry=draft.value}
    }
}
private struct LivePeople:View{
    @Binding var draft:LiveDraft
    @Environment(\.dismiss) var dismiss
    @State private var name=""
    @State private var people=[String]()
    private var handle:String{name.trimmingCharacters(in:.whitespacesAndNewlines).lowercased().trimmingCharacters(in:CharacterSet(charactersIn:"@"))}
    var body:some View{
        VStack{
            LiveHeader(name:"Close Friends",right:"checkmark",back:{dismiss()},action:{draft.people=people;draft.audience = .friends;dismiss()})
            HStack{
                TextField("Username",text:$name).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Add"){people.append(handle);name=""}.disabled(handle.range(of:"^[a-z0-9_.]{1,30}$",options:.regularExpression)==nil || people.contains(handle))
            }.padding(12).background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:12)).padding(.horizontal)
            Text("Preview list only. No invites or changes to Instagram.").font(.footnote).foregroundStyle(.secondary)
            List{ForEach(people,id:\.self){handle in HStack{Text("@"+handle);Spacer();Button{people.removeAll{$0==handle}}label:{Image(systemName:"xmark")}.accessibilityLabel("Remove")}}}.listStyle(.plain)
        }.onAppear{people=draft.people}
    }
}
private struct LivePlans:View{
    @Binding var draft:LiveDraft
    @Environment(\.dismiss) private var dismiss
    @AppStorage("live.plans.v1") private var data=Data()
    @State private var editing:LivePlan?
    @State private var removing:LivePlan?
    private var items:[LivePlan]{
        ((try? JSONDecoder().decode([LivePlan].self,from:data)) ?? []).sorted{$0.start<$1.start}
    }
    private func add(){editing=LivePlan(draft:draft,start:Date().addingTimeInterval(3600))}
    private func store(_ value:[LivePlan]){
        if let encoded=try? JSONEncoder().encode(value){data=encoded}
    }
    var body:some View{
        VStack(spacing:0){
            LiveHeader(name:"Your live videos",right:"plus",back:{dismiss()},action:add)
            if items.isEmpty{
                Spacer()
                VStack(spacing:10){
                    Image(systemName:"calendar").font(.system(size:23)).frame(width:74,height:74).background(Color(uiColor:.secondarySystemBackground),in:Circle()).padding(.bottom,9)
                    Text("Schedule a live video").font(.system(size:22,weight:.bold))
                    Text("Plan your live on this iPhone. Reminders are just for you and won’t appear on Instagram.").font(.system(size:14)).multilineTextAlignment(.center).padding(.horizontal,30)
                    Button("Get started"){add()}.font(.system(size:14,weight:.semibold)).foregroundStyle(.white).padding(.horizontal,20).frame(height:44).background(liveBlue,in:RoundedRectangle(cornerRadius:12)).padding(.top,5)
                }
                Spacer();Color.clear.frame(height:44)
            }else{
                List{
                    Section("On this iPhone"){
                        ForEach(items){item in
                            HStack{
                                Button{draft=item.draft;dismiss()}label:{
                                    VStack(alignment:.leading,spacing:6){
                                        Text(item.draft.title).font(.headline)
                                        Text(item.start.formatted(date:.abbreviated,time:.shortened)).font(.subheadline).foregroundStyle(.secondary)
                                        Text("Use in preview").font(.footnote).foregroundStyle(liveBlue)
                                    }.frame(maxWidth:.infinity,alignment:.leading)
                                }
                                Button{removing=item}label:{Image(systemName:"trash").frame(width:44,height:44)}.accessibilityLabel("Remove plan")
                            }.buttonStyle(.plain)
                        }
                    }
                }.listStyle(.plain)
            }
        }.fullScreenCover(item:$editing){item in
            LiveSchedule(plan:item){newPlan in store(items+[newPlan])}
                .preferredColorScheme(.light)
        }.confirmationDialog("Remove this local plan?",isPresented:Binding(get:{removing != nil},set:{if !$0{removing=nil}}),titleVisibility:.visible,presenting:removing){plan in
            Button("Remove",role:.destructive){
                UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers:[plan.id.uuidString])
                store(items.filter{$0.id != plan.id})
            }
        }
    }
}
private struct LiveSchedule:View{
    @State var plan:LivePlan
    let save:(LivePlan)->Void
    @Environment(\.dismiss) var dismiss
    @FocusState private var typing:Bool
    @State private var showTime=false
    @State private var setTime=false
    @State private var remind=false
    @State private var saving=false
    @State private var failed=false
    private func finish(){save(plan);dismiss()}
    @MainActor private func submit()async{
        guard !saving,setTime,plan.isValid(now:Date()) else{return}
        guard remind else{finish();return}
        saving=true
        defer{saving=false}
        let center=UNUserNotificationCenter.current()
        do{
            guard try await center.requestAuthorization(options:[.alert,.sound]) else{failed=true;return}
            let notice=UNMutableNotificationContent()
            notice.title="Live reminder"
            notice.body="Open QuietGram to review your live plan."
            notice.sound = .default
            let seconds=plan.start.timeIntervalSinceNow
            guard seconds>0 else{failed=true;return}
            let trigger=UNTimeIntervalNotificationTrigger(timeInterval:max(1,seconds),repeats:false)
            try await center.add(UNNotificationRequest(identifier:plan.id.uuidString,content:notice,trigger:trigger))
            finish()
        }catch{failed=true}
    }
    var body:some View{
        VStack(spacing:0){
            LiveHeader(name:"Live Video",back:{dismiss()})
            ScrollView{
                VStack(alignment:.leading,spacing:0){
                    TextField("Video title…",text:$plan.draft.title).focused($typing).submitLabel(.done).padding(.horizontal).frame(height:53)
                    Divider()
                    Button{typing=false;showTime=true}label:{
                        HStack{
                            Text("Start time");Spacer()
                            if setTime{Text(plan.start.formatted(date:.abbreviated,time:.shortened)).foregroundStyle(.secondary)}
                            Image(systemName:"chevron.right").font(.subheadline)
                        }.padding(.horizontal).frame(height:49).contentShape(Rectangle())
                    }
                    Divider()
                    Text("This plan stays on your iPhone. It won’t start a stream or appear on your profile.").font(.system(size:14)).foregroundStyle(.secondary).padding(16)
                    if setTime{Toggle("Remind me at start time",isOn:$remind).padding(.horizontal).tint(liveBlue)}
                }.font(.system(size:16))
            }
            LiveCTA(text:"Save live plan",enabled:setTime && plan.isValid(now:Date()) && !saving){Task{await submit()}}
        }.disabled(saving).buttonStyle(.plain).onAppear{typing=true}
        .sheet(isPresented:$showTime){
            VStack{
                DatePicker("Start time",selection:$plan.start,in:Date()...,displayedComponents:[.date,.hourAndMinute]).datePickerStyle(.wheel).labelsHidden()
                LiveCTA(text:"Done",enabled:plan.start>Date()){setTime=true;showTime=false}
            }.presentationDetents([.height(320)]).preferredColorScheme(.light)
        }.alert("Couldn’t set a reminder",isPresented:$failed){
            Button("Save without reminder"){finish()}
            Button("Cancel",role:.cancel){}
        }
    }
}
private func openAppSettings(){
    if let url=URL(string:UIApplication.openSettingsURLString){UIApplication.shared.open(url)}
}
private struct LiveSettings:View{
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) var phase
    @AppStorage("camera.front") var front=false
    @AppStorage("camera.right") var right=false
    @AppStorage("camera.liveGrid") var grid=false
    @AppStorage("camera.storyGrid") var storyGrid=false
    @AppStorage("camera.liveLabels") var labels=false
    @State private var access=PHPhotoLibrary.authorizationStatus(for:.readWrite)
    @State private var detail:StudioTab?
    private var allowed:Bool{access == .authorized || access == .limited}
    private func entry(_ key:StudioTab,_ name:String,_ icon:String)->some View{
        Button{detail=key}label:{
            HStack(spacing:12){
                Image(systemName:icon).font(.system(size:20)).frame(width:24)
                Text(name);Spacer();Image(systemName:"chevron.right").font(.system(size:13))
            }.frame(height:60).contentShape(Rectangle())
        }
    }
    private func side(_ value:Bool)->some View{
        Button{right=value}label:{
            HStack{Text(value ? "Right side":"Left side");Spacer();LiveRadio(checked:right==value)}
                .frame(height:60).contentShape(Rectangle())
        }
    }
    private var main:some View{
        VStack(alignment:.leading,spacing:0){
            entry(.story,"Story","plus.circle.dashed")
            entry(.reel,"Reels","play.square")
            entry(.live,"Live","dot.radiowaves.left.and.right")
            Divider()
            Text("Controls").bold().padding(.vertical,16)
            Toggle("Default to front camera",isOn:$front).frame(height:60)
            Text("Camera tools").padding(.top,14)
            Text("Choose which side of the screen you want your camera toolbar to be on.").font(.system(size:12)).foregroundStyle(.secondary).padding(.top,3).padding(.bottom,16)
            side(false);side(true)
            Divider()
            Text("Camera roll").bold().padding(.vertical,16)
            Toggle(isOn:Binding(get:{allowed},set:{_ in
                if access == .notDetermined{
                    Task{access=await PHPhotoLibrary.requestAuthorization(for:.readWrite)}
                }else{openAppSettings()}
            })){
                VStack(alignment:.leading,spacing:5){
                    Text("Allow access")
                    Text("Choose media for stories and reels. You can change which photos QuietGram can access in Settings.").font(.system(size:12)).foregroundStyle(.secondary)
                }
            }.padding(.top,16)
        }
    }
    var body:some View{
        VStack(spacing:0){
            LiveHeader(name:detail?.rawValue.capitalized ?? "Camera settings",left:detail==nil ? nil:"chevron.left",right:"checkmark",back:{detail=nil},action:{dismiss()})
            ScrollView{
                VStack(spacing:20){
                    switch detail{
                    case .story:Toggle("Show grid",isOn:$storyGrid)
                    case .live:
                        Toggle("Show grid",isOn:$grid)
                        Toggle("Keep tool labels visible",isOn:$labels)
                    default:main
                    }
                }.padding(.horizontal,16).padding(.top,6)
            }
        }.font(.system(size:16)).buttonStyle(.plain).tint(ink)
        .onChange(of:phase){if $0 == .active{access=PHPhotoLibrary.authorizationStatus(for:.readWrite)}}
        .sheet(isPresented:Binding(get:{detail == .reel},set:{if !$0{detail=nil}})){ReelConnection()}
    }
}
