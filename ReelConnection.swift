import SwiftUI
import CryptoKit
import VisionKit
import AVFoundation

enum Pairing {
    static func password()->String {
        let alphabet="ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
        return String((0..<16).map{_ in alphabet.randomElement()!})
    }
    static func decode(_ message:String,code:String)throws->MetaIdentity{
        let bad=ReelError("Invalid or expired QR. Keep this screen open and run ConnectQuietGram again with the code shown here.")
        guard message.hasPrefix("QG38.") || message.hasPrefix("QG39."),message.count<4000,
              let data=Data(base64Encoded:String(message.dropFirst(5))) else{throw bad}
        let plain:Data
        if message.hasPrefix("QG39."){
            guard let result=try? MetaLink.open(data) else{throw bad}
            plain=result
        }else{
            let key=SymmetricKey(data:SHA256.hash(data:Data(("QuietGram-v38-"+code).utf8)))
            guard let box=try? AES.GCM.SealedBox(combined:data),
                  let result=try? AES.GCM.open(box,using:key) else{throw bad}
            plain=result
        }
        guard let object=try? JSONSerialization.jsonObject(with:plain) as? [String:Any],
              let expires=object["expires"] as? Double,(0...320).contains(expires-Date().timeIntervalSince1970),
              let account=object["account"] as? String,let token=object["token"] as? String,
              (object["name"] as? String)?.lowercased()==Route.creator else{throw bad}
        let result=MetaIdentity(token:token,account:account)
        guard result.valid else{throw bad}
        return result
    }
}
struct ReelConnection:View{
    @Environment(\.dismiss) private var dismiss
    @State private var code=Pairing.password()
    @State private var manual=false
    private var initial:Bool=false
    init(initial:Bool=false){self.initial=initial}
    @State private var connected=false
    @State private var scanning=false
    @State private var pending:MetaIdentity?
    @State private var busy=false
    @State private var message=""
    @State private var disconnect=false
    @State private var replace=false
    @State private var consent=false
    private var groups:String{
        stride(from:0,to:16,by:4).map{String(code.dropFirst($0).prefix(4))}.joined(separator:" ")
    }
    private func scan(){
        Task{@MainActor in
            guard await AVCaptureDevice.requestAccess(for:.video),DataScannerViewController.isSupported,DataScannerViewController.isAvailable else{message="Allow camera access and make sure the iPhone supports QR scanning.";return}
            scanning=true
        }
    }
    private func connect(_ identity:MetaIdentity){
        guard !busy else{return}
        busy=true
        Task{@MainActor in
            defer{busy=false}
            let api=ReelDelivery(identity)
            defer{api.session.finishTasksAndInvalidate()}
            do{
                try await api.verify()
                try identity.save()
                MetaIdentity.didConnect()
                MovieLinks.reset();MovieLinks.warm(identity)
                #if DEBUG
                print("QuietGram Meta account verified and saved")
                #endif
                consent=identity.acceptedLink
                connected=true;replace=false;pending=nil;code=Pairing.password()
                message="Connected to @"+Route.creator
                if initial{dismiss()}
            }catch{
                message=(error as? ReelError)?.detail ?? "Unable to verify Meta. Check your connection."
                #if DEBUG
                print("QuietGram Meta setup verification failed")
                #endif
            }
        }
    }
    private var linkNotice:some View{
        Section{
            Toggle("Allow temporary video links for trials",isOn:$consent)
            Text("Share trial uploads your video to tmpfiles.org for a temporary public link. Anyone with the link can view it until it expires. Meta downloads it to publish as a manual trial. Regular reels go directly to Meta.").font(.footnote).foregroundStyle(.secondary)
        }
    }
    var body:some View{
        NavigationStack{
            Form{
                if !message.isEmpty{Section{Text(message).font(.callout)}}
                if connected && !replace{
                    Section("Instagram"){
                        Label("@"+Route.creator,systemImage:"checkmark.circle.fill").foregroundStyle(.green)
                        Button("Reconnect"){message="";replace=true}
                        Button("Disconnect this iPhone",role:.destructive){disconnect=true}
                    }
                    linkNotice
                    Button("Save permissions"){
                        do{
                            guard var existing=MetaIdentity.read() else{throw ReelError("Reconnect to Meta.")}
                            existing.acceptedLink=consent;try existing.save();dismiss()
                        }catch{message="Couldn’t update the connection."}
                    }
                }else{
                    Section{
                        Label("@"+Route.creator,systemImage:"person.crop.circle").font(.headline)
                        Text("חיבור אחד לפרסום רילס, טריילים ולנתונים הזמינים לחשבון. ההרשאה תישמר באייפון.").font(.subheadline)
                        if pending==nil{
                            Text("במק פתח את ConnectQuietGram.command. אם מוצג מזהה מכשיר, ודא שהוא תואם לפני שתאשר.")
                            Text(MetaLink.fingerprint(MetaLink.publicPart)).font(.system(size:22,weight:.semibold,design:.monospaced)).frame(maxWidth:.infinity)
                            DisclosureGroup("המק מבקש קוד בן 16 תווים?",isExpanded:$manual){
                                Text("הקלד את הקוד הזה בחלון במק בלבד.")
                                Text(groups).font(.system(size:20,weight:.bold,design:.monospaced)).minimumScaleFactor(0.65).lineLimit(1).privacySensitive()
                            }
                            Button{scan()}label:{Label("Scan QR",systemImage:"qrcode.viewfinder").frame(maxWidth:.infinity,minHeight:38)}.disabled(busy).buttonStyle(.borderedProminent)
                        }else{Label("QR received",systemImage:"checkmark.circle").foregroundStyle(.green)}
                    }header:{Text(MetaIdentity.needsRenewal ? "Reconnect Meta":"One-time setup")}
                    Section{
                        Text("החיבור שומר במחזיק המפתחות של האייפון הזה את הרשאות Meta של Trial Studio, לרבות הרשאות נוספות שכבר ניתנו לו. לחיצה על Share מפרסמת מיד. אפשר לנתק את החשבון בכל עת.").font(.footnote)
                    }
                    linkNotice
                }
                if busy{ProgressView("Checking account…")}
            }.navigationTitle("Connect Meta").navigationBarTitleDisplayMode(.inline)
            .toolbar{Button(initial && !connected ? "Later":"Done"){dismiss()}.disabled(busy)}
            .onAppear{
                if let identity=MetaIdentity.read(){connected=true;consent=identity.acceptedLink;replace=MetaIdentity.needsRenewal}
                #if DEBUG
                if !connected || replace{print("QuietGram pairing public",MetaLink.publicPart.base64EncodedString())}
                #endif
            }
            .onDisappear{if !scanning && !busy && (initial && (!connected || replace)){UserDefaults.standard.set(true,forKey:MetaIdentity.onboarding)}}
            .confirmationDialog("Remove this connection from QuietGram?",isPresented:$disconnect){
                Button("Disconnect",role:.destructive){
                    do{try MetaIdentity.remove();MovieLinks.reset();MetaIdentity.didConnect();UserDefaults.standard.set(true,forKey:MetaIdentity.onboarding);connected=false;code=Pairing.password();consent=false;message="Disconnected."}
                    catch{message="Couldn’t disconnect."}
                }
            }
        }.safeAreaInset(edge:.bottom){
            if let pending{
                Button("Connect & save permissions"){connect(pending)}
                    .disabled(busy).buttonStyle(.borderedProminent).padding().frame(maxWidth:.infinity).background(.regularMaterial)
            }
        }.interactiveDismissDisabled(busy).fullScreenCover(isPresented:$scanning){
            ZStack(alignment:.topLeading){
                PairingScanner{payload in
                    scanning=false
                    do{
                        var identity=try Pairing.decode(payload,code:code)
                        code=Pairing.password()
                        identity.acceptedLink=consent
                        pending=identity
                        message="QR received. Review permissions below and tap Connect & save permissions."
                    }catch{message=error.localizedDescription}
                }.ignoresSafeArea()
                Button("Cancel"){scanning=false}.foregroundStyle(.white).padding().background(.black.opacity(0.6),in:Capsule()).padding()
            }
        }.onChange(of:consent){pending?.acceptedLink=$0}
    }
}
private struct PairingScanner:UIViewControllerRepresentable{
    let found:(String)->Void
    func makeCoordinator()->Coordinator{Coordinator(found)}
    func makeUIViewController(context:Context)->DataScannerViewController{
        let scanner=DataScannerViewController(recognizedDataTypes:[.barcode(symbologies:[.qr])],qualityLevel:.accurate,recognizesMultipleItems:false,isHighlightingEnabled:true)
        scanner.delegate=context.coordinator
        DispatchQueue.main.async{try? scanner.startScanning()}
        return scanner
    }
    func updateUIViewController(_ controller:DataScannerViewController,context:Context){}
    static func dismantleUIViewController(_ controller:DataScannerViewController,coordinator:Coordinator){controller.stopScanning()}
    final class Coordinator:NSObject,DataScannerViewControllerDelegate{
        var found:((String)->Void)?
        init(_ callback:@escaping(String)->Void){found=callback}
        func dataScanner(_ dataScanner:DataScannerViewController,didAdd addedItems:[RecognizedItem],allItems:[RecognizedItem]){
            for item in addedItems{
                if case .barcode(let code)=item,let message=code.payloadStringValue,message.hasPrefix("QG38.") || message.hasPrefix("QG39."){
                    let fn=found;found=nil;dataScanner.stopScanning();fn?(message);return
                }
            }
        }
    }
}
