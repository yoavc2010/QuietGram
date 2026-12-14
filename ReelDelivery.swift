import Foundation
import CryptoKit
import Security

struct ReelOptions:Codable,Equatable {
    var coverMS=0
    var audio=""
    var tags=""
    var locationID=""
    var locationName=""
    var feed=true
    var handles:[String] {
        tags.lowercased().split{ $0.isWhitespace || $0=="," }.map{String($0.drop(while:{$0=="@"}))}
    }
    func fields(caption:String,trial:Bool,link:URL?) throws ->[String:String]{
        guard caption.count<=2200,handles.count<=20,Set(handles).count==handles.count,
              handles.allSatisfy({PersonalSurface.account($0) != nil}),coverMS>=0,
              locationID.isEmpty || MetaIdentity.number(locationID) else{
            throw ReelError("Check your caption, location and usernames. Use up to 20 different public usernames.")
        }
        var form=["media_type":"REELS","caption":caption,"thumb_offset":String(coverMS)]
        if !audio.isEmpty{form["audio_name"]=audio}
        if !locationID.isEmpty{form["location_id"]=locationID}
        if !handles.isEmpty{
            form["user_tags"]=String(decoding:try JSONEncoder().encode(handles.map{["username":$0]}),as:UTF8.self)
        }
        if trial {
            guard let link,ReelDelivery.isTemporary(link) else{throw ReelError("Trial video link unavailable. Nothing was published.")}
            form["video_url"]=link.absoluteString
            form["trial_params"] = #"{"graduation_strategy":"MANUAL"}"#
        } else {
            guard link==nil else{throw ReelError("Unexpected upload mode.")}
            form["upload_type"]="resumable"
            form["share_to_feed"]=feed ? "true":"false"
        }
        return form
    }
}
struct ReelError:LocalizedError {
    let detail:String
    let graphCode:Int?
    let belowThreshold:Bool
    init(_ detail:String,graphCode:Int?=nil,belowThreshold:Bool=false){
        self.detail=detail;self.graphCode=graphCode;self.belowThreshold=belowThreshold
    }
    var errorDescription:String?{detail}
}
struct MetaIdentity:Codable {
    let token:String
    let account:String
    var acceptedLink=false
    static func number(_ s:String)->Bool{!s.isEmpty && s.count<40 && s.utf8.allSatisfy{(48...57).contains($0)}}
    var valid:Bool{Self.number(account) && (15...4096).contains(token.utf8.count) && token.utf8.allSatisfy{(33...126).contains($0)}}
    static var query:[String:Any]{[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"QuietGram.instagram.publish.v1",kSecAttrAccount as String:Route.creator]}
    static func read()->Self?{
        var q=query;q[kSecReturnData as String]=true
        var item:CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&item)==errSecSuccess,let bytes=item as? Data,
              let result=try? JSONDecoder().decode(Self.self,from:bytes),result.valid else{return nil}
        return result
    }
    static func remove()throws{
        let result=SecItemDelete(query as CFDictionary)
        guard result==errSecSuccess || result==errSecItemNotFound else{throw ReelError("Couldn’t disconnect.")}
    }
    func save()throws{
        guard valid else{throw ReelError("Check your connection.")}
        let attrs=[kSecValueData as String:try JSONEncoder().encode(self),kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as [String:Any]
        let existing=SecItemUpdate(Self.query as CFDictionary,attrs as CFDictionary)
        let status=existing==errSecItemNotFound ? SecItemAdd(Self.query.merging(attrs){_,x in x} as CFDictionary,nil):existing
        guard status==errSecSuccess else{throw ReelError("Couldn’t save the connection to this iPhone.")}
    }
}
final class ReelTransport:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping @Sendable (URLRequest?)->Void){completionHandler(nil)}
    static func session()->URLSession {
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil;config.httpCookieStorage=nil;config.urlCredentialStorage=nil
        config.timeoutIntervalForRequest=90;config.timeoutIntervalForResource=600
        return URLSession(configuration:config,delegate:ReelTransport(),delegateQueue:nil)
    }
}
struct ReelDelivery {
    typealias JSON=[String:Any]
    let identity:MetaIdentity
    let session:URLSession
    let defaults:UserDefaults
    init(_ identity:MetaIdentity,session:URLSession=ReelTransport.session(),defaults:UserDefaults = .standard){
        self.identity=identity;self.session=session;self.defaults=defaults
    }
    static func isTemporary(_ url:URL)->Bool{
        url.scheme=="https" && ["tmpfiles.org","www.tmpfiles.org"].contains(url.host) && url.user==nil && url.password==nil && url.port==nil && url.path.hasPrefix("/dl/") && url.path.hasSuffix(".mp4")
    }
    private func temporary(_ file:URL,hash:SHA256.Digest)async throws->URL{
        let boundary=UUID().uuidString
        let error=ReelError("Couldn’t verify the temporary video link. No trial was published.")
        var request=URLRequest(url:URL(string:"https://tmpfiles.org/api/v1/upload")!)
        request.httpMethod="POST";request.setValue("multipart/form-data; boundary=\(boundary)",forHTTPHeaderField:"Content-Type")
        let temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:temp)}
        let prefix="--\(boundary)\r\nContent-Disposition: form-data; name=\"expire\"\r\n\r\n1800\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"trial.mp4\"\r\nContent-Type: video/mp4\r\n\r\n"
        try Data(prefix.utf8).write(to:temp,options:.completeFileProtection)
        let out=try FileHandle(forWritingTo:temp),input=try FileHandle(forReadingFrom:file)
        defer{try? out.close();try? input.close()}
        try out.seekToEnd()
        while let block=try input.read(upToCount:1<<20),!block.isEmpty{try Task.checkCancellation();try out.write(contentsOf:block)}
        try out.write(contentsOf:Data("\r\n--\(boundary)--\r\n".utf8));try out.close()
        let (data,response)=try await session.upload(for:request,fromFile:temp)
        guard Self.ok(response),let object=try? JSONSerialization.jsonObject(with:data) as? JSON,
              let raw=(object["data"] as? JSON)?["url"] as? String,var parts=URLComponents(string:raw),
              ["http","https"].contains(parts.scheme),parts.user==nil,parts.password==nil,parts.port==nil,
              ["tmpfiles.org","www.tmpfiles.org"].contains(parts.host),
              parts.path.range(of:#"^/(dl/)?[0-9]+/[A-Za-z0-9_.-]+\.mp4$"#,options:.regularExpression) != nil else{throw error}
        parts.scheme="https";parts.query=nil;parts.fragment=nil
        if !parts.path.hasPrefix("/dl/"){parts.path="/dl"+parts.path}
        guard let url=parts.url,Self.isTemporary(url) else{throw error}
        let (copy,res)=try await session.download(from:url)
        defer{try? FileManager.default.removeItem(at:copy)}
        guard Self.ok(res),try Self.digest(copy)==hash else{throw error}
        return url
    }
    static func digest(_ url:URL)throws->SHA256.Digest{
        let input=try FileHandle(forReadingFrom:url)
        defer{try? input.close()}
        var h=SHA256()
        while let block=try input.read(upToCount:1<<20),!block.isEmpty{try Task.checkCancellation();h.update(data:block)}
        return h.finalize()
    }
    static func ok(_ response:URLResponse)->Bool{(200...299).contains((response as? HTTPURLResponse)?.statusCode ?? 0)}
    private func parse(_ result:(Data,URLResponse))throws->JSON{
        let object=(try? JSONSerialization.jsonObject(with:result.0)) as? JSON
        if let failure=object?["error"] as? JSON{
            let code=failure["code"] as? Int ?? 0,sub=failure["error_subcode"] as? Int ?? 0
            if code==190{MetaIdentity.flagExpired(identity);throw ReelError("Your Meta connection expired. Reconnect to Meta.",graphCode:190)}
            let low=code==10 && (failure["message"] as? String)?.localizedCaseInsensitiveContains("not enough viewers")==true
            throw ReelError("Meta declined this request (\(code)/\(sub)). Check account access, posting limits and reel options.",graphCode:code,belowThreshold:low)
        }
        guard Self.ok(result.1),let object else{throw ReelError("Meta didn’t confirm the request.")}
        return object
    }
    private func graph(_ path:String,get:[String:String]=[:],post:[String:String]?=nil,timeout:TimeInterval?=nil)async throws->JSON {
        try Task.checkCancellation()
        guard identity.valid,let base=URL(string:"https://graph.facebook.com/v27.0/"+path),base.host=="graph.facebook.com" else{throw ReelError("Invalid account.")}
        func encode(_ items:[String:String])->String{
            var c=URLComponents()
            c.queryItems=items.map{URLQueryItem(name:$0.key,value:$0.value)}
            return (c.percentEncodedQuery ?? "").replacingOccurrences(of:"+",with:"%2B")
        }
        var request=URLRequest(url:get.isEmpty ? base:URL(string:base.absoluteString+"?"+encode(get))!)
        if let timeout{request.timeoutInterval=timeout}
        request.setValue("Bearer "+identity.token,forHTTPHeaderField:"Authorization")
        if let post {
            request.httpMethod="POST";request.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
            request.httpBody=Data(encode(post).utf8)
        }
        return try parse(await session.data(for:request))
    }
    // Look up one exact, explicitly submitted hashtag after Instagram returns no suggestions.
    // Cache only successful lookups, scoped to the connected account, without storing the search text.
    func lookupTag(_ query:String,now:Date=Date())async throws->SearchResource?{
        guard identity.valid,let tag=SearchResource.tag(query),
              let result=SearchResource(["/explore/tags/"+tag+"/","#"+tag,"",""],section:.tags,term:tag) else{return nil}
        let key="qg.verified.tag."+SHA256.hash(data:Data((identity.account+"/"+tag).utf8)).map{String(format:"%02x",$0)}.joined()
        if let date=defaults.object(forKey:key) as? Date,(0..<604800).contains(now.timeIntervalSince(date)){return result}
        let response=try await graph("ig_hashtag_search",get:["user_id":identity.account,"q":tag],timeout:6)
        guard let tags=response["data"] as? [JSON] else{throw ReelError("Tag lookup unavailable.")}
        guard tags.contains(where:{MetaIdentity.number($0["id"] as? String ?? "")}) else{return nil}
        defaults.set(now,forKey:key)
        return result
    }
    private static let movieFields="username,media_type,media_product_type,permalink,media_url"
    struct StoryFrame:Identifiable {
        let id:String
        let url:URL
        let video:Bool
        let date:Date
        let link:URL?
        let preview:URL?
    }
    // Only resolve the current owner's live media after a deliberate tap.
    func currentStories()async throws->[StoryFrame] {
        let fields="id,username,stories.limit(100){id,media_type,media_url,timestamp,permalink"
        let result:JSON
        do {result=try await graph(identity.account,get:["fields":fields+",thumbnail_url}"])}
        catch {
            try Task.checkCancellation()
            guard !MetaIdentity.needsRenewal else{throw error}
            result=try await graph(identity.account,get:["fields":fields+"}"])
        }
        guard result["id"] as? String==identity.account,
              (result["username"] as? String)?.lowercased()==Route.creator,
              let block=result["stories"] as? JSON,let rows=block["data"] as? [JSON],
              let owner=ProfileStory(Route.creator) else{return []}
        let iso=ISO8601DateFormatter()
        let now=Date()
        var seen=Set<String>()
        var frames=[StoryFrame]()
        for row in rows {
            guard let raw=row["timestamp"] as? String,let date=iso.date(from:raw) else{return []}
            if now.timeIntervalSince(date)>=86400 {continue}
            guard let id=row["id"] as? String,MetaIdentity.number(id),
                  let type=row["media_type"] as? String,["VIDEO","IMAGE"].contains(type),
                  let source=row["media_url"] as? String,let url=PersonalSurface.media(source)
            else{return []} // A missing item must not silently drop part of the story.
            if seen.insert(id).inserted {
                let link=owner.canonicalStory(row["permalink"] as? String)
                let preview=type=="VIDEO" ? (row["thumbnail_url"] as? String).flatMap(PersonalSurface.media):url
                frames.append(StoryFrame(id:id,url:url,video:type=="VIDEO",date:date,link:link,preview:preview))
            }
        }
        return frames.sorted{$0.date<$1.date}
    }
    static func storyValues(_ response:JSON,requested:[String])->[String:Int] {
        var out=[String:Int]()
        for row in response["data"] as? [JSON] ?? [] {
            guard let key=row["name"] as? String,requested.contains(key),
                  ["views","reach","replies"].contains(key) else{continue}
            let samples=row["values"] as? [JSON]
            let total=(row["total_value"] as? JSON)?["value"]
            let single=samples?.count==1 ? samples?.first?["value"]:nil
            guard let n=(total ?? single) as? NSNumber,CFGetTypeID(n) != CFBooleanGetTypeID(),
                  let count=Int(exactly:n),(0...1_000_000_000_000).contains(count) else{continue}
            out[key]=count
        }
        return out
    }
    func storyReach(_ frame:StoryFrame)async throws->Int?{
        guard MetaIdentity.number(frame.id),Date().timeIntervalSince(frame.date)<86400 else{return nil}
        let result=try await graph(frame.id+"/insights",get:["metric":"reach"])
        return Self.storyValues(result,requested:["reach"])["reach"]
    }
    func storyActivity(_ frame:StoryFrame)async throws->[String:Int] {
        guard MetaIdentity.number(frame.id),Date().timeIntervalSince(frame.date)<86400 else{return [:]}
        let keys=["reach","views","replies"]
        func query(_ names:[String])async throws->[String:Int] {
            let result=try await graph(frame.id+"/insights",get:["metric":names.joined(separator:",")])
            try Task.checkCancellation()
            return Self.storyValues(result,requested:names)
        }
        var failure:ReelError?
        do{
            let combined=try await query(keys)
            if !combined.isEmpty{return combined}
        }catch let problem as ReelError where problem.graphCode==100 || problem.belowThreshold {
            failure=problem
        }
        // A rejected metric must not erase the available metrics for this slide.
        // Do not retry permission, authentication, rate-limit or transport errors.
        var values=[String:Int]()
        for key in keys{
            do{
                if let n=try await query([key])[key]{values[key]=n}
            }catch let problem as ReelError where problem.graphCode==100 || problem.belowThreshold {
                if failure==nil || problem.belowThreshold {failure=problem}
            }catch{
                try Task.checkCancellation()
                if values.isEmpty{throw error}
                break
            }
        }
        if values.isEmpty,let failure{throw failure}
        return values
    }
    struct Engagement:Equatable {
        let likes:Int?
        let comments:Int?
    }
    static func engagement(_ result:JSON,allowed:Set<String>)->[String:Engagement]{
        func count(_ raw:Any?)->Int?{
            guard let n=raw as? NSNumber,CFGetTypeID(n) != CFBooleanGetTypeID(),let value=Int(exactly:n),value>=0 else{return nil}
            return value
        }
        var data=[String:Engagement]()
        for row in (result["data"] as? [JSON] ?? []).prefix(100){
            guard (row["username"] as? String)?.lowercased()==Route.creator,
                  row["media_type"] as? String=="VIDEO",let raw=row["permalink"] as? String,
                  let url=URL(string:raw),let ref=ReelRef(url:url),allowed.contains(ref.code) else{continue}
            let likes=count(row["like_count"]),comments=count(row["comments_count"])
            if likes != nil || comments != nil {data[ref.code]=Engagement(likes:likes,comments:comments)}
        }
        return data
    }
    func feedCounts(allowed:Set<String>)async throws->[String:Engagement]{
        guard !allowed.isEmpty else{return [:]}
        let result=try await graph(identity.account,get:["fields":"id,username,media.limit(50){username,media_type,permalink,like_count,comments_count}"])
        guard result["id"] as? String==identity.account,(result["username"] as? String)?.lowercased()==Route.creator,
              let media=result["media"] as? JSON else{throw ReelError("Unable to verify account.")}
        return Self.engagement(media,allowed:allowed)
    }
    func verifiedPlayback()async throws->[String:URL]?{
        let record:JSON
        do {
            record=try await graph(identity.account,get:["fields":"id,username,media.limit(100){"+Self.movieFields+"}"])
        }catch{
            try Task.checkCancellation()
            guard !MetaIdentity.needsRenewal else{throw error}
            try await verify()
            return nil
        }
        guard (record["username"] as? String)?.lowercased()==Route.creator,
              record["id"] as? String==identity.account else{throw ReelError("Account mismatch.")}
        return (record["media"] as? JSON).map(Self.movieURLs)
    }
    // Only for an already verified owner. Never send the Graph bearer to the CDN.
    func playbackLinks()async throws->[String:URL] {
        let result=try await graph(identity.account+"/media",get:["fields":Self.movieFields,"limit":"100"])
        return Self.movieURLs(result)
    }
    private static func movieURLs(_ result:JSON)->[String:URL] {
        var links=[String:URL]()
        for row in (result["data"] as? [JSON] ?? []).prefix(100) {
            guard (row["username"] as? String)?.lowercased()==Route.creator,
                  row["media_product_type"] as? String=="REELS",row["media_type"] as? String=="VIDEO",
                  let raw=row["permalink"] as? String,let permalink=URL(string:raw),
                  let ref=ReelRef(url:permalink),Route(permalink) == .reel(ref.code),
                  let address=row["media_url"] as? String,let cdn=PersonalSurface.media(address)
            else{continue}
            links[ref.code]=cdn
        }
        return links
    }
    func verify()async throws{
        let record=try await graph(identity.account,get:["fields":"id,username"],timeout:10)
        guard (record["username"] as? String)?.lowercased()==Route.creator,record["id"] as? String==identity.account else{throw ReelError("Connect only @"+Route.creator+".")}
    }
    // total_value is a period total. Request one complete reporting day at a
    // time, never distribute a multi-day number across dates.
    static func readings(_ result:JSON)->[String:Int]{
        let names=["views":"views","total_interactions":"interactions","reach":"reach"]
        var row=[String:Int]()
        for entry in result["data"] as? [JSON] ?? [] {
            guard let name=entry["name"] as? String,let key=names[name],
                  let total=entry["total_value"] as? JSON,let n=total["value"] as? NSNumber,
                  CFGetTypeID(n) != CFBooleanGetTypeID(),let count=Int(exactly:n),(0...1_000_000_000_000).contains(count) else{continue}
            row[key]=count
        }
        return row
    }
    struct Insights {
        var rows=DailyReport.Rows()
        var period=[String:String]()
        let end:Date
        var reference:Date
        var received=Date()
    }
    func insights(for report:DailyReport,days:Int,now:Date=Date())async throws->Insights {
        var update=Insights(end:DailyReport.end(now),reference:now)
        guard report.owner==Route.creator,ProfessionalRoute.periods.contains(days) else{return update}
        try await verify()
        func read(_ start:Date,_ until:Date,_ names:[String])async throws->[String:Int]{
            let result=try await graph(identity.account+"/insights",get:[
                "period":"day","metric_type":"total_value","metric":names.joined(separator:","),
                "since":String(Int(start.timeIntervalSince1970)),"until":String(Int(until.timeIntervalSince1970)-1)],timeout:10)
            return Self.readings(result).filter{key,_ in names.contains{DailyReport.apiNames[$0]==key}}
        }
        // Probe the newest dates in order. Only a successful empty response
        // means the latest date hasn't been published. Zero is a reported value.
        var checked=Set<String>()
        for lag in 0...2 {
            let candidate=DailyReport.pacific.date(byAdding:.day,value:-lag,to:now)!
            let range=DailyReport.interval(1,now:candidate)
            let day=DailyReport.dateKey(range.start)
            checked.insert(day)
            let counts:[String:Int]
            do {counts=try await read(range.start,range.until,DailyReport.apiNames.keys.sorted())}
            catch let error as ReelError where error.graphCode==100 {
                counts=try await read(range.start,range.until,["views"])
            }
            if !counts.isEmpty {update.rows[day]=counts}
            if counts["views"] != nil {update.reference=candidate;break}
        }
        // The API period can be available before individual daily buckets.
        if days<=30 {
            let range=DailyReport.interval(days,now:update.reference)
            do {update.period=try await read(range.start,range.until,DailyReport.apiNames.keys.sorted()).mapValues{$0.formatted()}}
            catch let error as ReelError where error.graphCode==100 { /* unsupported range, try individual dates */ }
        }
        // Retry views alone when a combined metric request is unsupported.
        // For longer periods only add disjoint complete windows of this additive metric.
        if update.period["views"]==nil {
            var remaining=days,stop=DailyReport.interval(days,now:update.reference).until,total=0
            while remaining>0 {
                let length=min(30,remaining)
                let start=DailyReport.pacific.date(byAdding:.day,value:-length,to:stop)!
                do {
                    guard let views=try await read(start,stop,["views"])["views"] else{break}
                    total+=views;remaining-=length;stop=start
                } catch let error as ReelError where error.graphCode==100 {break}
            }
            if remaining==0 {update.period["views"]=total.formatted()}
        }
        update.received=Date()
        var failures=0
        for request in report.requests(days:days,now:update.reference) where !checked.contains(request.day) && checked.count<7 {
            checked.insert(request.day)
            try Task.checkCancellation()
            do {
                let counts=try await read(request.start,request.until,request.metrics)
                if !counts.isEmpty {update.rows[request.day]=counts}
                failures=0
            } catch {
                try Task.checkCancellation()
                failures+=1
                if let code=(error as? ReelError)?.graphCode,[4,10,17,32,190,200,613].contains(code){break}
                if failures>=2 {break}
            }
        }
        return update
    }
    func places(_ query:String)async throws->[(String,String)]{
        let result=try await graph("pages/search",get:["q":query,"fields":"id,name,location","limit":"15"])
        return (result["data"] as? [JSON] ?? []).compactMap{
            guard let id=$0["id"] as? String,MetaIdentity.number(id),let name=$0["name"] as? String,$0["location"] is JSON else{return nil}
            return (id,name)
        }
    }
    private func direct(_ file:URL,size:Int,container:String) async throws{
        var r=URLRequest(url:URL(string:"https://rupload.facebook.com/ig-api-upload/v27.0/"+container)!)
        r.httpMethod="POST"
        for (key,value) in ["Authorization":"OAuth "+identity.token,"offset":"0","file_size":String(size),"Content-Type":"application/octet-stream"]{r.setValue(value,forHTTPHeaderField:key)}
        let response=try parse(await session.upload(for:r,fromFile:file))
        guard response["success"] as? Bool==true else{throw ReelError("Meta didn’t accept the video.")}
    }
    func send(file:URL,trial:Bool,caption:String,options:ReelOptions,progress:@escaping @MainActor(String)->Void)async throws {
        guard !trial || identity.acceptedLink else{throw ReelError("Enable temporary links in Meta settings to upload a trial.")}
        let size=try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard size>0,!trial || size<=100_000_000 else{throw ReelError("Trial video must be between 1 byte and 100 MB. Trim the clip and try again.")}
        _=try options.fields(caption:caption,trial:false,link:nil)
        await progress("Checking account…")
        try await verify()
        let hash=try Self.digest(file)
        let key="reel38-\(identity.account)-\(trial)-"+Data(hash).base64EncodedString()
        if let prior=defaults.string(forKey:key){
            if prior=="posted"{throw ReelError("This video was already shared in this mode.")}
            let check=try await graph(prior,get:["fields":"status_code"])
            if check["status_code"] as? String=="PUBLISHED"{defaults.set("posted",forKey:key);return}
            if !["ERROR","EXPIRED"].contains(check["status_code"] as? String ?? ""){
                throw ReelError("A previous share is unconfirmed. Check Instagram before trying again. No duplicate sent.")
            }
            defaults.removeObject(forKey:key)
        }
        await progress(trial ? "Preparing trial link…":"Preparing reel…")
        let link=trial ? try await temporary(file,hash:hash):nil
        let fields=try options.fields(caption:caption,trial:trial,link:link)
        let container=try await graph(identity.account+"/media",post:fields)
        guard let id=container["id"] as? String,MetaIdentity.number(id),!trial || container["is_trial_reel"] as? Bool != false else{throw ReelError("Unexpected reel type. Sharing stopped.")}
        if !trial{await progress("Uploading video…");try await direct(file,size:size,container:id)}
        await progress("Processing on Instagram…")
        for step in 0..<60 {
            if step>0 {try await Task.sleep(nanoseconds:5_000_000_000)}
            let state=try await graph(id,get:["fields":"status_code"])
            guard !trial || state["is_trial_reel"] as? Bool != false else{throw ReelError("Meta returned a regular reel. Sharing stopped.")}
            switch state["status_code"] as? String {
            case "IN_PROGRESS":continue
            case "FINISHED":
                try Task.checkCancellation()
                await progress(trial ? "Sharing trial…":"Sharing reel…")
                try Task.checkCancellation()
                defaults.set(id,forKey:key)
                let post:JSON
                do{post=try await graph(identity.account+"/media_publish",post:["creation_id":id])}
                catch let rejection as ReelError where rejection.detail.hasPrefix("Meta declined") || rejection.detail.contains("expired"){
                    defaults.removeObject(forKey:key);throw rejection
                }
                catch{throw ReelError("Share not confirmed. Check Instagram before retrying. No automatic retry.")}
                guard let media=post["id"] as? String,MetaIdentity.number(media) else{throw ReelError("No confirmation. Check Instagram before retrying.")}
                defaults.set("posted",forKey:key)
                if trial && post["is_trial_reel"] as? Bool==false{throw ReelError("Meta reported a regular reel. Check Instagram immediately.")}
                return
            default:throw ReelError("Instagram couldn’t process this video. No share was requested.")
            }
        }
        throw ReelError("Processing timed out before sharing. Keep the draft and try later.")
    }
}
