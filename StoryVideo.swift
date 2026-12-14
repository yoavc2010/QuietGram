import PhotosUI
import SwiftUI
@preconcurrency import AVFoundation
import AVKit
import UniformTypeIdentifiers
import Photos

struct Soundtrack {
    var file:URL
    var title:String
    var seconds:Double
}

struct StoryCut {
    var limit:Double=60
    var movieSeconds:Double=0
    var start:Double=0
    var duration:Double=15
    var original:Double=1
    var music:Soundtrack?
    var offset:Double=0
    var volume:Double=0.8
    var fill=false
    var maximum:Double {min(limit,movieSeconds>0 ? max(0,movieSeconds-start):limit)}
    var length:Double {min(maximum,duration)}
    mutating func setMovie(_ seconds:Double) {
        movieSeconds=seconds;start=0;duration=min(limit,seconds)
    }
    static func label(_ time:Double)->String {
        String(format:"%d:%02d",Int(time)/60,Int(time)%60)
    }
}
enum MovieProblem:Error {case source, encoding, missingSound}

enum StoryVideo {
    static func output(_ ext:String)->URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("qg-story-"+UUID().uuidString).appendingPathExtension(ext)
    }
    static func time(_ seconds:Double)->CMTime {CMTime(seconds:seconds, preferredTimescale:600)}
    static func measure(_ url:URL,audio:Bool) async throws ->Double {
        let asset=AVURLAsset(url:url)
        guard let track=try await asset.loadTracks(withMediaType:audio ? .audio:.video).first else {throw MovieProblem.source}
        let duration=try await track.load(.timeRange).duration.seconds
        guard duration.isFinite,duration>0.05 else{throw MovieProblem.source}
        return duration
    }
    static func copyMusic(_ input:URL) async throws ->Soundtrack {
        let access=input.startAccessingSecurityScopedResource()
        defer {if access {input.stopAccessingSecurityScopedResource()}}
        let file=output(input.pathExtension)
        do {
            try FileManager.default.copyItem(at:input,to:file)
            return Soundtrack(file:file,title:input.deletingPathExtension().lastPathComponent,seconds:try await measure(file,audio:true))
        } catch { try? FileManager.default.removeItem(at:file);throw error }
    }
    static func still(_ image:CGImage,seconds:Double,to url:URL,loop:[CGImage]=[]) async throws {
        let width=1080,height=1920
        let writer=try AVAssetWriter(outputURL:url,fileType:.mp4)
        let input=AVAssetWriterInput(mediaType:.video,outputSettings:[
            AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:width,AVVideoHeightKey:height])
        let adapter=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String:width,kCVPixelBufferHeightKey as String:height])
        guard writer.canAdd(input) else{throw MovieProblem.encoding}
        writer.add(input)
        guard writer.startWriting() else{throw writer.error ?? MovieProblem.encoding}
        writer.startSession(atSourceTime:.zero)
        guard let pool=adapter.pixelBufferPool else{throw MovieProblem.encoding}
        func pixel(_ frame:CGImage)throws->CVPixelBuffer{
            var storage:CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil,pool,&storage)
            guard let buffer=storage else{throw MovieProblem.encoding}
            CVPixelBufferLockBaseAddress(buffer,[])
            defer{CVPixelBufferUnlockBaseAddress(buffer,[])}
            guard let context=CGContext(data:CVPixelBufferGetBaseAddress(buffer),width:width,height:height,bitsPerComponent:8,
                 bytesPerRow:CVPixelBufferGetBytesPerRow(buffer),space:CGColorSpaceCreateDeviceRGB(),
                 bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue) else{throw MovieProblem.encoding}
            let scale=max(CGFloat(width)/CGFloat(frame.width),CGFloat(height)/CGFloat(frame.height))
            let w=CGFloat(frame.width)*scale,h=CGFloat(frame.height)*scale
            context.draw(frame,in:CGRect(x:(CGFloat(width)-w)/2,y:(CGFloat(height)-h)/2,width:w,height:h))
            return buffer
        }
        let first=try pixel(image)
        let rate=loop.isEmpty ? 1.0:15.0
        for i in 0..<Int(ceil(seconds*rate)) {
            try Task.checkCancellation()
            var attempts=0
            while !input.isReadyForMoreMediaData && writer.status == .writing && attempts<1000 {
                try await Task.sleep(nanoseconds:10_000_000);attempts+=1
            }
            let buffer=loop.isEmpty ? first:try pixel(loop[i%loop.count])
            guard input.isReadyForMoreMediaData,adapter.append(buffer,withPresentationTime:time(Double(i)/rate)) else{
                writer.cancelWriting();throw MovieProblem.encoding
            }
        }
        writer.endSession(atSourceTime:time(seconds));input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else{throw writer.error ?? MovieProblem.encoding}
    }
    static func export(movie:URL?,photo:CGImage?,cut:StoryCut,overlay:CGImage?=nil) async throws ->URL {
        let temp=output("mp4")
        defer {try? FileManager.default.removeItem(at:temp)}
        let length=cut.length
        guard length>0.05 && length<=cut.limit && length<=180 else{throw MovieProblem.source}
        if movie==nil {
            guard let photo else{throw MovieProblem.source}
            try await still(photo,seconds:length,to:temp)
        }
        let source=AVURLAsset(url:movie ?? temp)
        let composition=AVMutableComposition()
        guard let original=try await source.loadTracks(withMediaType:.video).first,
              let video=composition.addMutableTrack(withMediaType:.video,preferredTrackID:kCMPersistentTrackID_Invalid) else{throw MovieProblem.source}
        let range=try await original.load(.timeRange)
        let start=range.start + time(cut.start)
        let duration=CMTimeMinimum(range.end-start,time(length))
        guard duration.seconds>0 else{throw MovieProblem.source}
        try video.insertTimeRange(CMTimeRange(start:start,duration:duration),of:original,at:.zero)
        let size=try await original.load(.naturalSize)
        let transform=try await original.load(.preferredTransform)
        let rect=CGRect(origin:.zero,size:size).applying(transform)
        let frame=CGSize(width:1080,height:1920)
        guard rect.width>0,rect.height>0 else{throw MovieProblem.source}
        let sx=frame.width/rect.width,sy=frame.height/rect.height
        let z=cut.fill ? max(sx,sy):min(sx,sy)
        let mapping=transform.concatenating(.init(translationX:-rect.minX,y:-rect.minY))
            .concatenating(.init(scaleX:z,y:z))
            .concatenating(.init(translationX:(frame.width-rect.width*z)/2,y:(frame.height-rect.height*z)/2))
        let layer=AVMutableVideoCompositionLayerInstruction(assetTrack:video)
        layer.setTransform(mapping,at:.zero)
        let step=AVMutableVideoCompositionInstruction()
        step.timeRange=CMTimeRange(start:.zero,duration:duration)
        step.layerInstructions=[layer]
        let settings=AVMutableVideoComposition()
        settings.renderSize=frame
        settings.frameDuration=CMTime(value:1,timescale:30)
        settings.instructions=[step]
        if let overlay {
            let parent=CALayer(),footage=CALayer(),stickers=CALayer()
            parent.frame=CGRect(origin:.zero,size:frame)
            footage.frame=parent.bounds;stickers.frame=parent.bounds
            stickers.contents=overlay
            parent.addSublayer(footage);parent.addSublayer(stickers)
            settings.animationTool=AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer:footage,in:parent)
        }
        var gains:[AVAudioMixInputParameters]=[]
        func mix(_ asset:AVURLAsset,at start:CMTime,level:Double,required:Bool) async throws {
            guard level>0 else{return}
            guard let sound=try await asset.loadTracks(withMediaType:.audio).first else{
                if required {throw MovieProblem.missingSound};return
            }
            let span=try await sound.load(.timeRange)
            let first=CMTimeMaximum(start,span.start)
            let pad=first-start
            let available=CMTimeMinimum(span.end-first,duration-pad)
            guard available.seconds>0, let dest=composition.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else{
                if required {throw MovieProblem.missingSound};return
            }
            try dest.insertTimeRange(CMTimeRange(start:first,duration:available),of:sound,at:pad)
            let input=AVMutableAudioMixInputParameters(track:dest)
            input.setVolume(Float(level),at:.zero)
            if required && available.seconds>0.5 {
                let tail=time(0.2)
                input.setVolumeRamp(fromStartVolume:Float(level),toEndVolume:0,timeRange:CMTimeRange(start:pad+available-tail,duration:tail))
            }
            gains.append(input)
        }
        if movie != nil {try await mix(source,at:start,level:cut.original,required:false)}
        if let song=cut.music {try await mix(AVURLAsset(url:song.file),at:time(cut.offset),level:cut.volume,required:true)}
        let audio=AVMutableAudioMix();audio.inputParameters=gains
        let result=output("mp4")
        guard let session=AVAssetExportSession(asset:composition,presetName:AVAssetExportPresetHighestQuality) else {throw MovieProblem.encoding}
        session.videoComposition=settings
        if !gains.isEmpty {session.audioMix=audio}
        session.shouldOptimizeForNetworkUse=true
        if #available(iOS 18,macOS 15,*) {
            do { try await session.export(to:result,as:.mp4) }
            catch { try? FileManager.default.removeItem(at:result);throw error }
        } else {
            session.outputFileType = .mp4; session.outputURL=result
            await session.export()
        }
        guard session.status == .completed else {try? FileManager.default.removeItem(at:result);throw MovieProblem.encoding}
        return result
    }
}

struct SoundEditor:View {
    @Binding var cut:StoryCut
    let movie:URL?
    @Environment(\.dismiss) private var dismiss
    @State private var importing=false
    @State private var clip:PhotosPickerItem?
    @State private var soundPlayer:AVPlayer?
    @State private var sourcePlayer:AVPlayer?
    @State private var playing=false
    @State private var unavailable=false
    @State private var loading=false
    @State private var playID=UUID()
    private func stop(){
        sourcePlayer?.pause();soundPlayer?.pause()
        playing=false;playID=UUID()
    }
    private func play(){
        if playing {stop();return}
        let token=UUID()
        playID=token
        sourcePlayer=movie.map{AVPlayer(url:$0)}
        soundPlayer=cut.music.map{AVPlayer(url:$0.file)}
        sourcePlayer?.volume=Float(cut.original)
        soundPlayer?.volume=Float(cut.volume)
        sourcePlayer?.currentItem?.forwardPlaybackEndTime=StoryVideo.time(cut.start+cut.length)
        soundPlayer?.currentItem?.forwardPlaybackEndTime=StoryVideo.time(cut.offset+cut.length)
        playing=true
        Task {@MainActor in
            await sourcePlayer?.seek(to:StoryVideo.time(cut.start),toleranceBefore:.zero,toleranceAfter:.zero)
            await soundPlayer?.seek(to:StoryVideo.time(cut.offset),toleranceBefore:.zero,toleranceAfter:.zero)
            guard token==playID else{return}
            sourcePlayer?.play();soundPlayer?.play()
            try? await Task.sleep(nanoseconds:UInt64(cut.length*1e9))
            if token==playID {stop()}
        }
    }
    private func setMusic(_ sound:Soundtrack?) {
        stop();soundPlayer=nil
        if let old=cut.music?.file {try? FileManager.default.removeItem(at:old)}
        cut.music=sound;cut.offset=0
        if sound != nil && movie != nil && cut.original==1 {cut.original=0.3}
    }
    private func row(_ name:String,_ label:String,_ value:Binding<Double>,_ low:Double,_ high:Double)->some View {
        VStack(spacing:2) {
            HStack {Text(name); Spacer();Text(label).monospacedDigit().foregroundStyle(.secondary)}
            if high>low {Slider(value:value,in:low...high,onEditingChanged:{_ in stop()}).environment(\.layoutDirection,.leftToRight)}
        }.font(.subheadline)
    }
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(spacing:18){
                    HStack {
                        Button {importing=true} label:{Label("קובץ שמע",systemImage:"music.note").frame(maxWidth:.infinity)}
                        PhotosPicker(selection:$clip,matching:.videos) {Label("קול מסרטון",systemImage:"waveform").frame(maxWidth:.infinity)}
                    }.font(.subheadline.bold()).buttonStyle(.bordered).controlSize(.large)
                    if loading {ProgressView()}
                    if let song=cut.music {
                        HStack {
                            Image(systemName:"music.note").frame(width:45,height:45)
                                .background(LinearGradient(colors:[.purple,.pink,.orange],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:11))
                            VStack(alignment:.leading){Text(song.title).font(.headline).lineLimit(1);Text(StoryCut.label(song.seconds)).font(.caption).foregroundStyle(.secondary)}
                            Spacer()
                            Button {setMusic(nil)} label:{Image(systemName:"xmark.circle.fill").font(.title2)}
                        }
                        row("התחלת המוזיקה",StoryCut.label(cut.offset),$cut.offset,0,max(0,song.seconds-0.1))
                        row("עוצמת המוזיקה","\(Int(cut.volume*100))%",$cut.volume,0,1)
                        if song.seconds-cut.offset+0.05 < cut.length {
                            Text("המוזיקה תסתיים לפני סוף הסרטון").font(.footnote).foregroundStyle(.orange)
                        }
                        Divider()
                    } else {
                        Text("אפשר לבחור שיר מהקבצים באייפון או לקחת את השמע מסרטון בגלריה.").font(.footnote).foregroundStyle(.secondary)
                    }
                    if movie != nil {
                        row("התחלת הווידאו",StoryCut.label(cut.start),$cut.start,0,max(0,cut.movieSeconds-1))
                            .onChange(of:cut.start){_ in cut.duration=min(cut.duration,cut.maximum)}
                        row("צליל מקורי","\(Int(cut.original*100))%",$cut.original,0,1)
                        Toggle("מילוי המסך בחיתוך לצדדים",isOn:$cut.fill).font(.subheadline)
                    }
                    row(cut.limit>60 ? "משך הריל":"משך הסטורי",StoryCut.label(cut.length),$cut.duration,min(1,cut.maximum),cut.maximum)
                    if movie != nil || cut.music != nil {
                        Button(action:play){Label(playing ? "עצירה":"האזנה למיקס",systemImage:playing ? "pause.fill":"play.fill")
                            .font(.headline).frame(maxWidth:.infinity).padding(.vertical,12).background(.white,in:Capsule()).foregroundStyle(.black)}
                    }
                }.padding(18)
            }
            .navigationTitle("מוזיקה וחיתוך").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("סיום"){dismiss()}.disabled(loading)}}
        }
        .preferredColorScheme(.dark).environment(\.layoutDirection,.rightToLeft)
        .fileImporter(isPresented:$importing,allowedContentTypes:[.audio]){result in
            guard case let .success(url)=result else{return}
            Task {@MainActor in
                loading=true;defer{loading=false}
                do {setMusic(try await StoryVideo.copyMusic(url))} catch {unavailable=true}
            }
        }
        .task(id:clip){
            guard let clip else{return}
            loading=true;defer{loading=false;self.clip=nil}
            do {
                guard let sample=try await clip.loadTransferable(type:StoryMovie.self) else {throw MovieProblem.source}
                do {
                    let length=try await StoryVideo.measure(sample.url,audio:true)
                    setMusic(Soundtrack(file:sample.url,title:"שמע מהגלריה",seconds:length))
                } catch {try? FileManager.default.removeItem(at:sample.url);throw error}
            } catch {unavailable=true}
        }
        .interactiveDismissDisabled(loading)
        .alert("לא נמצא שמע זמין בקובץ",isPresented:$unavailable){Button("אישור",role:.cancel){}}
        .onDisappear{stop()}
    }
}

struct MovieReview:View {
    let output:ExportedStory
    let direct:Bool
    let link:URL?
    let useFile:(URL)->Void
    @State private var player:AVPlayer
    @State private var suite=false
    @State private var saved=false
    @State private var saving=false
    @State private var failed=false
    @Environment(\.dismiss) private var dismiss
    init(output:ExportedStory,direct:Bool,link:URL?,useFile:@escaping (URL)->Void){
        self.output=output;self.direct=direct;self.link=link;self.useFile=useFile
        _player=State(initialValue:AVPlayer(url:output.url))
    }
    private func save(){
        saving=true
        Task { @MainActor in
            defer{saving=false}
            let auth=await PHPhotoLibrary.requestAuthorization(for:.addOnly)
            guard auth == .authorized || auth == .limited else{failed=true;return}
            do {
                let url=output.url
                try await PHPhotoLibrary.shared().performChanges{
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL:url)
                }
                saved=true
            } catch {failed=true}
        }
    }
    var body:some View {
        VStack(spacing:10) {
            HStack{
                Button("חזרה לעריכה"){player.pause();dismiss()}.disabled(saving)
                Spacer()
                Button(action:save){Label(saved ? "נשמר":"שמירה",systemImage:saved ? "checkmark":"arrow.down.to.line")}.disabled(saved || saving)
            }.font(.headline).padding(.horizontal,18)
            VideoPlayer(player:player).aspectRatio(9/16,contentMode:.fit)
                .clipShape(RoundedRectangle(cornerRadius:18))
                .frame(maxWidth:.infinity,maxHeight:.infinity)
            Button {
                player.pause()
                if direct {useFile(output.url)} else {suite=true}
            } label:{
                Text(direct ? "המשך לסטורי":"המשך ליצירת סטורי ב־Meta").font(.headline).frame(maxWidth:.infinity).padding(.vertical,14)
                    .background(Color.white,in:Capsule()).foregroundStyle(.black)
            }.disabled(saving).padding(.horizontal)
            Text(direct ? "הפרסום יתבצע באישור שלך":"Meta תיפתח בתוך QuietGram. ייתכן שתידרש כניסה.")
                .font(.footnote).foregroundStyle(.secondary).padding(.bottom,6)
        }.background(Color.black.ignoresSafeArea()).preferredColorScheme(.dark).tint(.white)
            .environment(\.layoutDirection,.rightToLeft)
            .onAppear{if !suite {player.play()}}
            .onDisappear{player.pause()}
            .fullScreenCover(isPresented:$suite){ProfessionalView(upload:output.url,link:link).tint(.blue)}
            .alert("לא ניתן לשמור את הסרטון",isPresented:$failed){Button("אישור",role:.cancel){}}
    }
}

// DEBUG-MEDIA
#if DEBUG
struct MediaChecks {
    static func tone(_ url:URL) throws {
        let format=AVAudioFormat(standardFormatWithSampleRate:44100,channels:1)!
        let sample=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:88200)!
        sample.frameLength=88200
        for i in 0..<88200 {sample.floatChannelData![0][i]=Float(0.12*sin(Double(i)*2*Double.pi*440/44100))}
        let audio=try AVAudioFile(forWriting:url,settings:format.settings)
        try audio.write(from:sample)
    }
    static func run() async throws {
        let url=StoryVideo.output("caf")
        defer{try? FileManager.default.removeItem(at:url)}
        try tone(url)
        let context=CGContext(data:nil,width:180,height:320,bitsPerComponent:8,bytesPerRow:720,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red:0.2,green:0.3,blue:0.8,alpha:1);context.fill(CGRect(x:0,y:0,width:180,height:320))
        let blue=context.makeImage()!
        context.setFillColor(red:0.9,green:0.2,blue:0.15,alpha:1);context.fill(CGRect(x:0,y:0,width:180,height:320))
        let loopURL=StoryVideo.output("mp4")
        defer{try? FileManager.default.removeItem(at:loopURL)}
        try await StoryVideo.still(blue,seconds:1,to:loopURL,loop:[blue,context.makeImage()!])
        let animation=AVURLAsset(url:loopURL)
        let loopLength=try await animation.load(.duration).seconds
        guard abs(loopLength-1)<0.08,let track=try await animation.loadTracks(withMediaType:.video).first,
              try await track.load(.nominalFrameRate)>14 else{throw MovieProblem.encoding}
        print("QuietGram story loop duration and frame rate OK")
        var cut=StoryCut()
        cut.duration=1.5
        cut.offset=0.15
        cut.music=Soundtrack(file:url,title:"tone",seconds:2)
        let draft=try await StoryVideo.export(movie:nil,photo:context.makeImage(),cut:cut)
        defer{try? FileManager.default.removeItem(at:draft)}
        cut.setMovie(try await StoryVideo.measure(draft,audio:false))
        cut.start=0.25;cut.duration=1;cut.original=0.45;cut.volume=0.6
        context.clear(CGRect(x:0,y:0,width:180,height:320))
        context.setFillColor(red:1,green:0,blue:0,alpha:1)
        context.fill(CGRect(x:60,y:120,width:60,height:80))
        let mixed=try await StoryVideo.export(movie:draft,photo:nil,cut:cut,overlay:context.makeImage())
        defer{try? FileManager.default.removeItem(at:mixed)}
        let asset=AVURLAsset(url:mixed)
        guard let video=try await asset.loadTracks(withMediaType:.video).first,
              let audio=try await asset.loadTracks(withMediaType:.audio).first else{throw MovieProblem.encoding}
        let size=try await video.load(.naturalSize)
        let length=try await asset.load(.duration).seconds
        let generator=AVAssetImageGenerator(asset:asset)
        let sampleFrame=try await generator.image(at:CMTime(value:1,timescale:2)).image
        guard let pixel=sampleFrame.cropping(to:CGRect(x:540,y:960,width:1,height:1)),
              let rgb=CGContext(data:nil,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{throw MovieProblem.encoding}
        rgb.draw(pixel,in:CGRect(x:0,y:0,width:1,height:1))
        guard let color=rgb.data?.assumingMemoryBound(to:UInt8.self),color[0]>180,color[2]<80 else{throw MovieProblem.encoding}
        print("QuietGram video sticker pixel verified")
        let reader=try AVAssetReader(asset:asset)
        let output=AVAssetReaderTrackOutput(track:audio,outputSettings:[AVFormatIDKey:kAudioFormatLinearPCM,AVLinearPCMBitDepthKey:16,AVLinearPCMIsFloatKey:false,AVLinearPCMIsBigEndianKey:false,AVLinearPCMIsNonInterleaved:false])
        reader.add(output)
        guard reader.startReading(), let sample=output.copyNextSampleBuffer(),let bytes=CMSampleBufferGetDataBuffer(sample) else{throw MovieProblem.missingSound}
        let count=CMBlockBufferGetDataLength(bytes)
        var samples=[Int16](repeating:0,count:count/2)
        _=samples.withUnsafeMutableBytes{CMBlockBufferCopyDataBytes(bytes,atOffset:0,dataLength:count,destination:$0.baseAddress!)}
        guard samples.contains(where:{abs(Int($0))>100}),abs(length-1)<0.08,size==CGSize(width:1080,height:1920) else{throw MovieProblem.encoding}
        print("QuietGram media test: 1080x1920, mixed PCM verified")
    }
    @MainActor static func checkOnce(){
        let key="QuietGram.mix.checked.40"
        guard !UserDefaults.standard.bool(forKey:key) else {return}
        UserDefaults.standard.set(true,forKey:key)
        Task {
            do { try await run() }
            catch { print("QuietGram media test failed: "+String(describing:error)) }
        }
    }
}
#endif
