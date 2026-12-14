import Foundation

enum Route: Equatable {
    case external, feed, page, reel(String)
    static let creator="quietgram_example"
    static let myReels=URL(string:"https://www.instagram.com/"+creator+"/reels/")!
    static func isCreator(_ url:URL?) ->Bool {
        guard let url, Route(url) == .page else{return false}
        return ["/"+creator,"/"+creator+"/reels"].contains(url.path.lowercased())
    }
    static let home = URL(string: "https://www.instagram.com/")!
    static let inbox = URL(string: "https://www.instagram.com/direct/inbox/")!
    static let login = URL(string: "https://www.instagram.com/accounts/login/")!
    static func isSignIn(_ url: URL?) -> Bool {
        guard let url, Route(url) == .page else { return false }
        if ["accountscenter.instagram.com", "accounts.instagram.com"].contains(url.host?.lowercased()) { return true }
        let path = url.path.lowercased() + "/"
        return ["/accounts/login/", "/accounts/onetap/", "/accounts/password/", "/accounts/signup/",
                "/accounts/emailsignup/", "/accounts/two_factor/", "/challenge/", "/checkpoint/",
                "/auth_platform/", "/two_factor/", "/passkeys/", "/auth/", "/oauth/", "/login/"].contains(where: path.hasPrefix)
    }
    init(_ url: URL) {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443,
              ["www.instagram.com","instagram.com","m.instagram.com","accountscenter.instagram.com","accounts.instagram.com"].contains(url.host?.lowercased() ?? "") else {
            self = .external; return
        }
        let p = url.path.split(separator: "/").map(String.init)
        let first = p.first?.lowercased()
        if first == "reel" || first == "reels" {
            self = p.count == 2 && !["audio","trending","videos","create","explore","topics"].contains(p[1].lowercased()) ? .reel(p[1]) : .feed
        } else if p.count >= 2 && first != "share" && p[1].lowercased() == "reel" {
            self = p.count == 3 ? .reel(p[2]) : .feed
        } else if p.count >= 2 && p[1].lowercased() == "reels" {
            self = p.count==2 && first==Self.creator && ["www.instagram.com","instagram.com","m.instagram.com"].contains(url.host?.lowercased() ?? "") ? .page:.feed
        } else { self = .page }
    }
    func permits(_ next: Route) -> Bool {
        if next == .external || next == .feed { return false }
        if case .reel(let a) = self, case .reel(let b) = next { return a == b }
        return true
    }
}

// The phone recording shows a 345 × 60 pt bar at rest and 290 × 50
// while reading. Different thresholds prevent flicker at the top bounce.
enum FeedChrome {
    // The notification below the heart shares this space with the native story.
    static let controlsHeight:CGFloat=56
    static let storyHeight:CGFloat=120
    static var headerHeight:CGFloat {controlsHeight+storyHeight}

    static func compact(offset:CGFloat,wasCompact:Bool)->Bool {
        offset.isFinite && offset > (wasCompact ? 12 : 40)
    }
    static func sideInset(width:CGFloat,compact:Bool)->CGFloat {
        let preferred=width*(compact ? 50.0:22.5)/390
        return max(0,min(preferred,(width-240)/2))
    }
    static func videoHeight(width:CGFloat,viewport:CGFloat)->CGFloat {
        min(width*620/390,max(width,viewport*1.05))
    }
}

enum DockItem: String, CaseIterable, Identifiable {
    case home, new, inbox, search, profile
    var id: String { rawValue }
    var label: String {
        switch self {
        case .home: return "בית"
        case .new: return "יצירה"
        case .inbox: return "הודעות"
        case .search: return "חיפוש"
        case .profile: return "פרופיל"
        }
    }
    func symbol(selected: Bool) -> String {
        let name: String
        switch self {
        case .home: name = "house"
        case .new: return "plus.app"
        case .inbox: name = "paperplane"
        case .search: return "magnifyingglass"
        case .profile: name = "person.crop.circle"
        }
        return name + (selected ? ".fill" : "")
    }
}

// Resolve Cancel only to a live navigation page. A search, modal, discarded
// web view or partially restored tab must never become the return destination.
enum SearchExit {
    static func destination(url:URL?,selected:DockItem?,ready:Bool)->DockItem? {
        guard ready,let url,Route(url) == .page,!Route.isSignIn(url) else{return nil}
        if PersonalSurface(url) == .home {return .home}
        guard let selected,selected == .profile || selected == .inbox,
              selected.destination(url.path) != nil else{return nil}
        return selected
    }
}
struct DockState: Equatable {
    let items: [DockItem]
    let selected: DockItem?
    let unread: Bool
    let thumbnail: Data?
    func selecting(_ tab: DockItem) -> DockState {
        DockState(items: items, selected: tab, unread: unread, thumbnail: thumbnail)
    }
    private init(items: [DockItem], selected: DockItem, unread: Bool, thumbnail: Data?) {
        self.items=items
        self.selected=selected
        self.unread=unread
        self.thumbnail=thumbnail
    }
    init?(_ message: [String], url: URL?) {
        var payload=message
        if let last=payload.last, last.hasPrefix("jpeg:"), last.utf8.count <= 24000 {
            payload.removeLast()
            thumbnail=Data(base64Encoded:String(last.dropFirst(5)))
        } else { thumbnail=nil }
        guard let url, Route(url) == .page, !Route.isSignIn(url),
              ["www.instagram.com","instagram.com","m.instagram.com"].contains(url.host?.lowercased() ?? ""),
              !(["/direct/t/", "/accounts/", "/stories/", "/create/"].contains { (url.path.lowercased()+"/").hasPrefix($0) }),
              (6...7).contains(payload.count) else { return nil }
        let keys = Array(payload.dropFirst(2))
        items = DockItem.allCases.filter { keys.contains($0.rawValue) }
        guard items.count == keys.count, items.contains(.home), items.contains(.inbox),
              items.contains(.search), items.contains(.profile) else { return nil }
        selected = DockItem(rawValue:payload[0])
        unread = payload[1] == "unread"
    }
}

extension DockItem {
    var targetScript:String {"window.quietTarget?.('\(rawValue)')"}
    // Only keep a tab alive for navigation destinations the site itself supplied.
    func destination(_ path: String) -> URL? {
        guard path.hasPrefix("/"), !path.hasPrefix("//"), !path.contains("?"), !path.contains("#"),
              let url = URL(string: path, relativeTo: Route.home)?.absoluteURL,
              url.host == Route.home.host, Route(url) == .page, !Route.isSignIn(url) else { return nil }
        let parts = path.split(separator:"/").map(String.init)
        switch self {
        case .home: guard path == "/" else { return nil }
        case .inbox: guard parts == ["direct","inbox"] || parts == ["direct"] else { return nil }
        case .search: guard parts == ["explore"] || parts == ["search"] else { return nil }
        case .profile:
            guard parts.count == 1, let name = parts.first, !["accounts","direct","stories","create","explore","search","notifications","activity","more",".",".."].contains(name.lowercased()),
                  name.range(of:"^[a-zA-Z0-9._]{1,30}$",options:.regularExpression) != nil else { return nil }
        case .new: return nil
        }
        return path.hasSuffix("/") ? url : url.appendingPathComponent("", isDirectory: true)
    }
}

enum PersonalSurface:Equatable {
    case home,search
    init?(_ url:URL?) {
        guard let url,Route(url) == .page,!Route.isSignIn(url) else{return nil}
        switch url.path.lowercased().split(separator:"/").first {
        case nil:self = .home
        case "explore","search":self = .search
        default:return nil
        }
    }
    static func account(_ input:String)->URL? {
        var name=input.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        if name.first=="@"{name.removeFirst()}
        guard !name.isEmpty,!name.contains(".."),!name.hasPrefix("."),!name.hasSuffix("."),
              !["p","reel","reels","tags","directory","about","legal","tv","api","challenge","web","login","logout","oauth","developer"].contains(name) else{return nil}
        return DockItem.profile.destination("/"+name+"/")
    }
    static func media(_ text:String)->URL? {
        guard text.count<8192,let url=URL(string:text),url.scheme=="https",let host=url.host?.lowercased(),
              url.user==nil,url.password==nil,url.port==nil,
              host.hasSuffix(".cdninstagram.com") || host.hasSuffix(".fbcdn.net") else{return nil}
        return url
    }
    static func isVideo(_ url:URL,known:CreatorClip?)->Bool {
        if known?.inTrials==true {return false}
        if case .reel(let code)=Route(url){return code==url.lastPathComponent}
        return known?.code==url.lastPathComponent && url.deletingLastPathComponent().lastPathComponent=="p"
    }
    static func post(_ path:String,owner:String)->URL? {
        guard let account=account(owner),path.lowercased().hasPrefix("/"+account.lastPathComponent.lowercased()+"/"),
              path.range(of:"^/[A-Za-z0-9._]{1,30}/(p|reel)/[A-Za-z0-9_-]{4,40}/?$",options:.regularExpression) != nil else{return nil}
        return URL(string:path,relativeTo:Route.home)?.absoluteURL
    }
}

enum StoryGate {
    static func permitted(_ url: URL?) -> Bool {
        guard let url, Route(url) == .page, !Route.isSignIn(url),
              ["www.instagram.com","instagram.com","m.instagram.com"].contains(url.host?.lowercased() ?? "") else { return false }
        return ["/","","/stories/create","/stories/create/"].contains(url.path.lowercased())
    }
}

enum ProfessionalRoute {
    static let periods=[7,14,30,60,90]
    static func insights(_ days:Int) -> URL {
        let period = ProfessionalRoute.periods.contains(days) ? days : 30
        return URL(string:"https://www.instagram.com/accounts/insights/?timeframe=\(period)")!
    }
    static let suite = URL(string:"https://business.facebook.com/latest/home")!
    static let reports = URL(string:"https://business.facebook.com/latest/insights/overview")!
    static func business(_ url:URL?) -> Bool {
        guard let url, url.scheme=="https", url.host?.lowercased()=="business.facebook.com",
              url.user==nil, url.password==nil, url.port==nil || url.port==443 else{return false}
        return url.path.hasPrefix("/latest/") || url.path.hasPrefix("/business/")
    }
    static func allows(_ url:URL) -> Bool {
        guard url.scheme=="https",url.user==nil,url.password==nil,url.port==nil || url.port==443,
              let host=url.host?.lowercased() else{return false}
        let parts=url.path.lowercased().split(separator:"/").map(String.init)
        if parts.contains("reels") || parts.contains("reel") || parts.contains("watch"){return false}
        if ["business.facebook.com","business-suite.facebook.com"].contains(host) {return true}
        if ["www.facebook.com","m.facebook.com","facebook.com","accountscenter.facebook.com","accountscenter.instagram.com","accounts.instagram.com","accounts.meta.com"].contains(host) {
            return ["login","login.php","login.php/","dialog","checkpoint","recover","two_step_verification","two_factor","security","auth","auth_platform","privacy","consent","device","v21.0","v22.0","v23.0","v24.0","v25.0","v26.0","v27.0","business","oauth","confirmemail.php","help"].contains(parts.first ?? "")
        }
        guard ["www.instagram.com","instagram.com","m.instagram.com"].contains(host) else{return false}
        return ["accounts","insights","professional_dashboard","professional","business","challenge","auth_platform","checkpoint","oauth","privacy","consent","login","direct_login","auth","two_factor","api"].contains(parts.first ?? "")
    }
}

enum StoryDestination {
    static func valid(_ input:String) -> URL? {
        let raw=input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !raw.isEmpty,raw.utf8.count<=2048,
              raw.rangeOfCharacter(from:.whitespacesAndNewlines.union(.controlCharacters))==nil,
              !raw.contains("\\"),!raw.hasPrefix("/") else{return nil}
        let full=raw.contains("://") ? raw : "https://"+raw
        guard let url=URL(string:full),url.scheme?.lowercased()=="https",
              url.user==nil,url.password==nil,let host=url.host,host.contains("."),
              !host.split(separator:".",omittingEmptySubsequences:false).contains(where:{$0.isEmpty}),
              url.port==nil || url.port==443 else{return nil}
        return url
    }
}

enum InsightsReader {
    static let script = #"""
    (() => {
      if(location.protocol!=='https:'||!['www.instagram.com','instagram.com','m.instagram.com'].includes(location.hostname)
         ||!/^\/(accounts\/insights|insights|professional_dashboard)(\/|$)/.test(location.pathname))return {};
      const root=document.querySelector('main,[role="main"]')||document.body;
      if(!root)return {};
      const labels={
        views:['views','total views','צפיות','מספר צפיות','מספר הצפיות','סה"כ צפיות'],
        viewers:['viewers','unique viewers','צופים','צופים ייחודיים'],
        reach:['accounts reached','reach','חשבונות שנחשפו','חשבונות שהגעת אליהם','תפוצה','חשיפה','חשבונות שנחשפו לתוכן'],
        interactions:['interactions','content interactions','total interactions','אינטראקציות','אינטראקציות עם תוכן','פעולות גומלין'],
        engaged:['accounts engaged','חשבונות שקיימו אינטראקציה','חשבונות שהיו מעורבים'],
        activity:['profile activity','פעילות בפרופיל','פעילות פרופיל'],
        visits:['profile visits','profile views','ביקורים בפרופיל','כניסות לפרופיל','צפיות בפרופיל'],
        taps:['external link taps','website taps','לחיצות על קישורים חיצוניים','הקשות על קישורים חיצוניים','לחיצות על קישור חיצוני'],
        total:['total followers','סך העוקבים','סה"כ עוקבים','מספר העוקבים'],
        net:['net followers','net follows','עוקבים נטו'],unfollows:['unfollows','ביטולי מעקב'],
        follows:['follows','עוקבים חדשים','מעקבים'],
        likes:['likes','לייקים','סימוני לייק'],comments:['comments','תגובות'],shares:['shares','שיתופים'],saves:['saves','שמירות'],
        followers:['followers','עוקבים'],others:['non-followers','non followers','מי שאינם עוקבים','לא עוקבים','אנשים שלא עוקבים אחריך'],
        reels:['reels','סרטוני רילס','סרטוני reels','רילס'],stories:['stories','סטוריז'],posts:['posts','פוסטים']
      };
      const lookup=new Map(Object.entries(labels).flatMap(([key,values])=>values.map(v=>[v,key])));
      const clean=s=>s.replace(/[\u200b-\u200f\u202a-\u202e\u2066-\u2069]/g,'').replace(/[\u00a0\u202f]/g,' ').trim().replace(/[׀:]+$/,'').trim();
      const lines=root.innerText.split(/[\n\t]+/).map(clean).filter(Boolean);
      const period=lines.map(s=>s.match(/^(?:last\s+|past\s+|ב[־-]?)?(7|14|30|60|90)\s+(?:days|הימים האחרונים|ימים אחרונים|ימים)(?=$|[ (·,|])/i)).find(Boolean);
      // Accept a concrete range in the report header. A duration alone is ambiguous.
      const months=['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'];
      const heb=['ינואר','פברואר','מרץ','אפריל','מאי','יוני','יולי','אוגוסט','ספטמבר','אוקטובר','נובמבר','דצמבר'];
      function endpoint(raw) {
        const s=raw.toLowerCase().replace(/[׳'.,]/g,' ').replace(/\s+/g,' ').trim();
        let m=s.match(/^(\d{1,2})\/(\d{1,2})(?:\/(\d{4}))?$/);
        if(m)return [+m[1],+m[2],m[3]||''];
        m=s.match(/^(?:([a-z]+) )?(\d{1,2})(?: ([a-zא-ת]+))?(?: (\d{4}))?$/);
        if(!m || (m[1] && m[3]))return;
        let name=m[1]||m[3]||'';
        if(name.startsWith('ב'))name=name.slice(1);
        let mon=months.indexOf(name.slice(0,3))+1 || heb.findIndex(x=>name.length>=2 && x.startsWith(name))+1;
        if(name && !mon)return;
        return [+m[2],mon,m[4]||''];
      }
      let range=[];
      for(let line of lines.slice(0,18)){
        if(/^(views|total views|צפיות|מספר הצפיות)$/i.test(line))break;
        if(period && line.startsWith(period[0]))line=line.slice(period[0].length);
        const pair=line.replace(/^[·,|:(\s]+|\)+$/g,'').split(/\s*(?:[-–—−־]| עד | to )\s*/);
        if(pair.length!==2)continue;
        const a=endpoint(pair[0]),b=endpoint(pair[1]);
        if(!a||!b||!(a[1]||b[1]))continue;
        a[1] ||= b[1]; b[1] ||= a[1];
        range=[...a,...b].map(String);
        break;
      }
      const count=/^(\d+(?:[., ]\d+)*(?:\s?(?:K|M|B|אלף|מיליון))?)$/i;
      const pct=/^(\d+(?:[.,]\d+)?)\s?%$/;
      const items=[];
      function push(s){
        const key=lookup.get(s.toLowerCase());
        if(key)items.push({key});
        else if(/^[+−-][\d.,]+$/.test(s))items.push({signed:s});
        else if(count.test(s))items.push({num:s});
        else if(pct.test(s))items.push({pct:s});
        else items.push({});
      }
      for(const line of lines) {
        const pair=line.match(/^(.+?)[: ]+\s*(\d[\d.,]*(?:[KMB%])?)$/i);
        const rev=line.match(/^(\d[\d.,]*(?:[KMB%])?)\s+(.+)$/i);
        if(pair&&lookup.has(clean(pair[1]).toLowerCase())) {push(clean(pair[1]));push(pair[2]);}
        else if(rev&&lookup.has(clean(rev[2]).toLowerCase())) {push(rev[1]);push(clean(rev[2]));}
        else push(line);
      }
      const data={},parts=new Set(['followers','others','posts','stories','reels']);
      let group='',used=new Set();
      for(let i=0;i<items.length;i++) {
        const k=items[i].key;
        if(!k)continue;
        if(['views','interactions','activity','total'].includes(k))group=k;
        // Instagram may group all content labels before the corresponding percentages.
        const content=x=>['reels','posts','stories'].includes(x);
        if(content(k)&&['views','interactions'].includes(group)&&content(items[i+1]?.key)){
          let end=i;
          while(content(items[end]?.key))end++;
          let after=end;
          while(items[after]?.pct)after++;
          if(end-i===after-end&&new Set(items.slice(i,end).map(x=>x.key)).size===end-i) {
            for(let j=i;j<end;j++){
              data[group+'_'+items[j].key]??=items[end+j-i].pct;
              used.add(end+j-i);
            }
          }
          i=after-1;
          continue;
        }
        if(k==='followers'&&items[i+1]?.num&&items[i+2]?.key==='total'){
          data.total=items[i+1].num;used.add(i+1);continue;
        }
        const percent=parts.has(k);
        if(percent&&!['views','interactions'].includes(group))continue;
        const key=percent?group+'_'+k:k;
        if(data[key])continue;
        const field=percent?'pct':(k==='net'&&items[i+1]?.signed?'signed':'num');
        const order=[i+1,i-1];
        const j=order.find(n=>!used.has(n)&&items[n]?.[field]);
        if(j===undefined)continue;
        data[key]=items[j][field];used.add(j);
      }
      // Accept only explicitly labelled percentages and hourly measurements.
      const gender=lines.findIndex(x=>/^(gender|מגדר)$/i.test(x));
      if(gender>=0){
        const scope=lines.slice(gender+1,gender+7);
        for(const [key,pattern] of [['women',/^(women|female|נשים)$/i],['men',/^(men|male|גברים)$/i]]){
          const idx=scope.findIndex(x=>pattern.test(x));
          if(idx>=0&&pct.test(scope[idx+1]||''))data[key]=scope[idx+1];
        }
      }
      const ages=lines.findIndex(x=>/^(age range|age ranges|טווח גילאים|טווח גילי העוקבים|טווח גילים)$/i.test(x));
      if(ages>=0){
        for(let i=ages+1;i<Math.min(ages+24,lines.length-1);i++){
          const k=lines[i].replace(/[–−]/g,'-').replace(/\s+/g,'');
          if(['13-17','18-24','25-34','35-44','45-54','55-64','65+'].includes(k)&&pct.test(lines[i+1]))data['age'+k]=lines[i+1];
        }
      }
      const active=lines.findIndex(x=>/^(most active times|follower active times|זמני הפעילות של העוקבים|השעות הפעילות ביותר)$/i.test(x));
      if(active>=0){
        const scope=lines.slice(active+1,active+40);
        const time=x=>/^(12|3|6|9)\s*([ap])(?:m)?$/i.exec(x);
        const asHour=m=>Number(m[1])%12+(m[2].toLowerCase()==='p'?12:0);
        const hours={};
        const number=x=>/^\d{1,3}(?:,\d{3})+$|^\d+$/.test(x||'');
        for(let i=0;i<scope.length;i++){
          const m=time(scope[i]);
          if(m&&number(scope[i+1]))hours['hour'+asHour(m)]=scope[i+1];
          if(m&&asHour(m)===0 && i+16<=scope.length){
            const labels=scope.slice(i,i+8).map(time),counts=scope.slice(i+8,i+16);
            if(labels.every((t,k)=>t&&asHour(t)===k*3)&&counts.every(number)){
              counts.forEach((v,k)=>hours['hour'+k*3]=v);break;
            }
          }
        }
        if(Object.keys(hours).length===8)Object.assign(data,hours);
      }
      return {data,range,days:period?.[1]||'',shape:items.map(o=>o.key||(o.pct?'%':o.num?'#':'_')).join(' ').replace(/(_ )+/g,'_ ').slice(0,270)};
    })()
    """#
}

import CryptoKit

struct DashboardSample:Codable,Identifiable,Equatable {
    let day:Date
    var counts:[String:Int]
    var id:Date {day}
}

enum DashboardSeries {
    static func owner(_ path:String)->String? {
        guard let url=DockItem.profile.destination(path) else{return nil}
        return SHA256.hash(data:Data(url.lastPathComponent.lowercased().utf8)).map{String(format:"%02x",$0)}.joined()
    }
    static func count(_ raw:String)->Int? {
        guard raw.range(of:"^(?:[0-9]+|[0-9]{1,3}(?:[, .][0-9]{3})+)$",options:.regularExpression) != nil else{return nil}
        return Int(raw.filter{$0.isNumber})
    }
    static func fraction(_ raw:String?)->Double? {
        guard let raw, raw.last=="%",let n=Double(raw.dropLast().trimmingCharacters(in:.whitespaces).replacingOccurrences(of:",",with:".")),(0...100).contains(n) else{return nil}
        return n/100
    }
    static func readings(_ report:[String:String])->[String:Int] {
        var result=[String:Int]()
        for field in ["views","viewers","reach","interactions","total","visits","taps","follows","unfollows","engaged","activity","net"] {
            guard let raw=report[field] else{continue}
            let sign=field=="net" && ["-","−","+"].contains(String(raw.prefix(1)))
            if let n=count(sign ? String(raw.dropFirst()) : raw) {result[field]=sign && !raw.hasPrefix("+") ? -n:n}
        }
        return result
    }
    static func updated(_ history:[DashboardSample],_ report:[String:String],now:Date=Date())->[DashboardSample] {
        let today=Calendar.current.startOfDay(for:now)
        let cutoff=Calendar.current.date(byAdding:.day,value:-89,to:today)!
        var samples=history.filter{$0.day >= cutoff && $0.day < today}
        var daily=history.first{$0.day==today}?.counts ?? [:]
        daily.merge(readings(report)){_,fresh in fresh}
        if !daily.isEmpty {samples.append(DashboardSample(day:today,counts:daily))}
        return samples.sorted{$0.day<$1.day}
    }
    static func save(owner:String,period:Int,report:[String:String],directory:URL)throws->[DashboardSample] {
        guard owner.count==64,owner.allSatisfy(\.isHexDigit),ProfessionalRoute.periods.contains(period) else{return []}
        let folder=directory.appendingPathComponent("QuietInsights",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let file=folder.appendingPathComponent(owner+"-\(period).json")
        let saved=(try? JSONDecoder().decode([DashboardSample].self,from:Data(contentsOf:file))) ?? []
        let result=updated(saved,report)
        if saved != result {try JSONEncoder().encode(result).write(to:file,options:[.atomic,.completeFileProtection])}
        return result
    }
}

struct TrendWindow {
    let samples:[DashboardSample]
    let start:Date
    let end:Date
    var drawable:Bool {samples.count>=2}
    func card(metric:String,total:String?)->(value:String,note:String)? {
        if let total {return (total,"")}
        if metric=="views" {return ("—","Awaiting API total")}
        guard let last=samples.last,let n=last.counts[metric] else{return nil}
        if ["views","interactions","visits","clicks","follows"].contains(metric) {
            let count=samples.compactMap{$0.counts[metric]}.reduce(0,+)
            return (count.formatted(),"\(samples.count) days reported")
        }
        return (n.formatted(),last.day.formatted(.dateTime.day().month(.abbreviated)))
    }
    let segments:[Date:Int]
    let isolated:Set<Date>
    init(metric:String,days:Int,daily:[DashboardSample],now:Date=Date()) {
        let cal=Calendar.current
        let start=cal.startOfDay(for:now)
        let cutoff=cal.date(byAdding:.day,value:1-days,to:start) ?? start
        self.start=cutoff;self.end=start
        samples=daily.filter{$0.day>=cutoff && $0.day<=start && $0.counts[metric] != nil}.sorted{$0.day<$1.day}
        var groups=[Date:Int](),dots=Set<Date>(),group=0
        for (i,s) in samples.enumerated() {
            let left=i>0 && cal.isDate(s.day,inSameDayAs:cal.date(byAdding:.day,value:1,to:samples[i-1].day)!)
            let right=i+1<samples.count && cal.isDate(samples[i+1].day,inSameDayAs:cal.date(byAdding:.day,value:1,to:s.day)!)
            if !left {group+=1}
            if !left && !right {dots.insert(s.day)}
            groups[s.day]=group
        }
        segments=groups;isolated=dots
    }
}

struct DailyReport:Decodable {
    typealias Rows=[String:[String:Int]]
    let owner:String
    let asset:String
    let business:String
    var daily:Rows
    static func matches(_ range:[String],days:Int,now:Date=Date())->Bool {
        guard range.count==6,ProfessionalRoute.periods.contains(days) else{return false}
        let dates=[interval(days,now:now).start,end(now)]
        for (i,d) in dates.enumerated() {
            let c=pacific.dateComponents([.day,.month,.year],from:d)
            guard Int(range[i*3])==c.day,Int(range[i*3+1])==c.month,
                  range[i*3+2].isEmpty || Int(range[i*3+2])==c.year else{return false}
        }
        return true
    }
    static func label(days:Int,now:Date=Date())->String {
        let f=DateFormatter()
        f.locale=Locale(identifier:"en_US_POSIX");f.timeZone=pacific.timeZone;f.dateFormat="MMM d"
        return f.string(from:interval(days,now:now).start)+" – "+f.string(from:end(now))
    }
    var periods:[String:[String:String]]?=nil
    func summary(days:Int,now:Date=Date())->[String:String] {
        periods?[Self.dateKey(Self.end(now))+"/"+String(days)] ?? [:]
    }
    // The graph and the range total are separate measurements. A period total
    // must never be turned into an invented daily count.
    static func resolve(saved:[String:String],sums:[String:String],web:[String:String],
                        verified:Bool,period:[String:String])->[String:String] {
        var result=saved
        if !verified {result.merge(web){_,v in v}}
        result.merge(sums){_,v in v}
        if verified {result.merge(web){old,v in DashboardSeries.count(v)==nil && DashboardSeries.count(old) != nil ? old:v}}
        result.merge(period){_,v in v}
        // The account-level views figure comes only from the verified Insights API.
        result["views"]=period["views"]
        return result
    }
    static func interval(_ days:Int,now:Date)->(start:Date,until:Date) {
        let until=pacific.startOfDay(for:now)
        return (pacific.date(byAdding:.day,value:-days,to:until)!,until)
    }
    static let apiNames=["views":"views","reach":"reach","total_interactions":"interactions"]
    func requests(days:Int,now:Date)->[(day:String,start:Date,until:Date,metrics:[String])] {
        let range=Self.interval(1,now:now)
        var gaps=[Int](),older=[Int]()
        let count=min(90,max(30,days))
        for i in 0..<count {
            let date=Self.pacific.date(byAdding:.day,value:-i,to:range.start)!
            let row=daily[Self.dateKey(date)]
            if Self.apiNames.values.contains(where:{row?[$0]==nil}) {gaps.append(i)}
            else if i>=3 {older.append(i)}
        }
        // Always try yesterday. Rotate through other gaps so a permanently
        // unavailable date cannot block the rest of the history.
        func rotating(_ list:[Int],step:Int)->[Int] {
            guard !list.isEmpty else{return []}
            let index=Int(abs(now.timeIntervalSince1970)/300)*step % list.count
            return Array(list[index...])+Array(list[..<index])
        }
        let priority=Array(0..<3)+Array(gaps.prefix(3)).filter{$0>=3}
        let rest=rotating(Array(gaps.dropFirst(3)).filter{$0>=3},step:1)
        let offsets=Array((priority+rest).prefix(7))+Array(rotating(older,step:1).prefix(1))
        return offsets.prefix(7).map { i in
            let start=Self.pacific.date(byAdding:.day,value:-i,to:range.start)!
            let key=Self.dateKey(start)
            let names=Self.apiNames.filter{i<3 || !gaps.contains(i) || daily[key]?[$0.value]==nil}.keys.sorted()
            return (key,start,Self.pacific.date(byAdding:.day,value:1,to:start)!,names)
        }
    }
    // Read saved rows again immediately before committing an asynchronous
    // response so concurrent profile and dashboard updates preserve other days.
    mutating func commit(_ rows:Rows,now:Date=Date()) throws {
        if let stored=try? JSONDecoder().decode(Rows.self,from:Data(contentsOf:file)){merge(stored,now:now)}
        merge(rows,now:now)
        try save()
    }
    static func cached(account:String?)->Self? {
        if let saved=load(){return saved}
        guard let account,!account.isEmpty,account.allSatisfy(\.isNumber) else{return nil}
        var result=Self(owner:Route.creator,asset:account,business:"",daily:[:])
        if let rows=try? JSONDecoder().decode(Rows.self,from:Data(contentsOf:result.file)){result.merge(rows)}
        return result
    }
    // A total needs all reporting dates. Never fill a missing day with zero.
    func sum(_ metric:String,days:Int,now:Date=Date())->Int? {
        guard (1...90).contains(days),["views","interactions","visits","clicks","follows"].contains(metric) else{return nil}
        let last=Self.end(now)
        var total=0
        for i in 0..<days {
            guard let d=Self.pacific.date(byAdding:.day,value:-i,to:last),
                  let n=daily[Self.dateKey(d)]?[metric], n>=0,n<=Int.max-total else{return nil}
            total+=n
        }
        return total
    }
    // Only compare like-for-like, complete, non-overlapping reporting periods.
    func change(_ metric:String,days:Int,now:Date=Date())->Double? {
        guard ["views","interactions","visits","clicks","follows"].contains(metric),
              days>0,days<=45 else{return nil}
        let last=Self.end(now)
        var current=0.0,previous=0.0
        for i in 0..<(days*2) {
            guard let d=Self.pacific.date(byAdding:.day,value:-i,to:last),
                  let n=daily[Self.dateKey(d)]?[metric], n>=0 else{return nil}
            if i<days {current+=Double(n)} else {previous+=Double(n)}
        }
        guard previous>0 else{return nil}
        return (current-previous)/previous*100
    }
    static let keys=["views","reach","interactions","visits","clicks","follows"]
    static var pacific:Calendar {
        var c=Calendar(identifier:.gregorian);c.timeZone=TimeZone(identifier:"America/Los_Angeles")!;return c
    }
    static func dateKey(_ date:Date)->String {
        let c=pacific.dateComponents([.year,.month,.day],from:date)
        return String(format:"%04d-%02d-%02d",c.year!,c.month!,c.day!)
    }
    static func end(_ now:Date=Date())->Date {pacific.date(byAdding:.day,value:-1,to:pacific.startOfDay(for:now))!}
    static func local(_ date:Date)->Date {
        var calendar=Calendar(identifier:.gregorian);calendar.timeZone = .current
        return calendar.date(from:pacific.dateComponents([.year,.month,.day],from:date))!
    }
    func samples(now:Date=Date())->[DashboardSample] {
        let end=Self.end(now)
        return (-89...0).compactMap { i in
            let d=Self.pacific.date(byAdding:.day,value:i,to:end)!
            guard let counts=daily[Self.dateKey(d)] else{return nil}
            return DashboardSample(day:Self.local(d),counts:counts)
        }
    }
    var url:URL {
        return reportURL(days:30)
    }
    func reportURL(days:Int,now:Date=Date())->URL {
        let end=Self.end(now),start=Self.interval(min(90,max(30,days)),now:now).start
        let json="{\"end\":\"\(Self.dateKey(end))\",\"start\":\"\(Self.dateKey(start))\"}"
        var u=URLComponents(string:"https://business.facebook.com/latest/insights/results")!
        u.queryItems=[URLQueryItem(name:"business_id",value:business),URLQueryItem(name:"asset_id",value:asset),URLQueryItem(name:"time_range",value:json.addingPercentEncoding(withAllowedCharacters:.alphanumerics))]
        return u.url!
    }
    var file:URL {CreatorIndex.local.deletingLastPathComponent().appendingPathComponent("Daily-"+asset+".json")}
    static func load()->Self? {
        guard let u=Bundle.main.url(forResource:"CreatorIndex",withExtension:"json"),
              let data=try? Data(contentsOf:u),var report=try? JSONDecoder().decode(Self.self,from:data),
              report.owner==Route.creator,[report.asset,report.business].allSatisfy({!$0.isEmpty && $0.allSatisfy(\.isNumber)}) else{return nil}
        if let saved=try? JSONDecoder().decode(Rows.self,from:Data(contentsOf:report.file)) {report.merge(saved)}
        return report
    }
    mutating func merge(_ rows:Rows,now:Date=Date()) {
        let last=Self.end(now)
        let first=Self.dateKey(Self.pacific.date(byAdding:.day,value:-89,to:last)!)
        let final=Self.dateKey(last)
        for (day,row) in rows where day>=first && day<=final {
            let clean=row.filter{Self.keys.contains($0.key) && (0...1_000_000_000_000).contains($0.value)}
            daily[day,default:[:]].merge(clean){_,fresh in fresh}
        }
        daily=daily.filter{$0.key>=first && $0.key<=final}
    }
    func save() throws {
        var destination=file
        try FileManager.default.createDirectory(at:destination.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(daily).write(to:destination,options:[.atomic,.completeFileProtection])
        var flags=URLResourceValues();flags.isExcludedFromBackup=true
        try? destination.setResourceValues(flags)
    }
    // Only read the labelled accessibility tables of the selected Instagram report.
    static let script = #"""
    if(location.origin!=='https://business.facebook.com'||location.pathname.replace(/\/$/,'')!=='/latest/insights/results')return {};
    const params=new URLSearchParams(location.search);
    if(params.get('asset_id')!==asset || params.get('business_id')!==business)return {};
    const ig=Array.from(document.querySelectorAll('[role="combobox"]')).some(e=>/^(Instagram|אינסטגרם)$/i.test(e.textContent.replace(/[\u200b-\u200f\u2066-\u2069]/g,'').trim()));
    if(!ig)return {};
    const labels={'צפיות':'views','views':'views','reach':'reach','תפוצה':'reach','content interactions':'interactions','אינטראקציות עם תוכן':'interactions','קליקים על קישור':'clicks','link clicks':'clicks','ביקורים':'visits','visits':'visits','עוקבים':'follows','follows':'follows'};
    const out={};
    for(const table of document.querySelectorAll('table')){
      let node=table,head;
      while(node && !(head=node.querySelector('h3,[role="heading"][aria-level="3"]')))node=node.parentElement;
      const key=labels[head?.textContent.trim().toLowerCase()];
      if(!key || node.querySelectorAll('table').length!==1 || table.rows.length!==2)continue;
      const [ts,values]=Array.from(table.rows,r=>Array.from(r.cells,c=>c.textContent.trim()));
      if(ts.length!==values.length || ts.length>91 || ! /^(Primary|ראשי|ראשית)$/i.test(values[0]))continue;
      for(let i=1;i<ts.length;i++){
        if(!/^(?:\d{10}|\d{13})$/.test(ts[i]) || !/^(?:\d{1,12}|\d{1,3}(?:,\d{3}){1,3})$/.test(values[i]))continue;
        const d=new Date(Number(ts[i])*(ts[i].length===13?1:1000));
        if(![7,8].includes(d.getUTCHours())||d.getUTCMinutes()||d.getUTCSeconds())continue;
        const day=d.toISOString().slice(0,10);
        (out[day]??={})[key]=Number(values[i].replace(/,/g,''));
      }
    }
    return out;
    """#
}

struct CreatorClip:Decodable,Identifiable {
    let code:String
    let posted:TimeInterval
    let caption:String
    let trial:Bool
    let sharedToFeed:Bool?
    // Observation is specific to this media shortcode, not to the source movie.
    var observedTrial:TimeInterval? = nil
    var snapshot:[String:String]? = nil
    var knownTrial:Bool {observedTrial != nil || trial}
    var inTrials:Bool {sharedToFeed != true && (knownTrial || sharedToFeed == false)}
    var observedDate:Date? {observedTrial.map(Date.init(timeIntervalSince1970:))}
    var inHome:Bool {!trial && sharedToFeed == true}
    let views:Int?
    let likes:Int?
    let comments:Int?
    let cover:Data?
    var id:String{code}
    var date:Date{Date(timeIntervalSince1970:posted)}
    var url:URL{Route.home.appendingPathComponent("reel").appendingPathComponent(code,isDirectory:true)}
}
struct CreatorIndex:Decodable {
    let owner:String
    let updated:TimeInterval
    let items:[CreatorClip]
    static var local:URL{FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("CreatorIndex.json")}
    static func verified(_ bytes:Data)throws->Self {
        guard bytes.count<20_000_000 else{throw CocoaError(.fileReadTooLarge)}
        let decoded=try JSONDecoder().decode(Self.self,from:bytes)
        guard decoded.owner==Route.creator,decoded.updated>0,decoded.updated<=Date().timeIntervalSince1970+86400,
              !decoded.items.isEmpty,decoded.items.count<=500,Set(decoded.items.map(\.code)).count==decoded.items.count,
              decoded.items.allSatisfy({$0.code.range(of:"^[a-zA-Z0-9_-]{4,40}$",options:.regularExpression) != nil && $0.posted>0 && $0.posted<=decoded.updated+600 && ($0.views ?? 0)>=0 && $0.caption.count<=500 && ($0.cover?.count ?? 0)<=200000}) else{throw CocoaError(.fileReadCorruptFile)}
        for item in decoded.items {
            if let observed=item.observedTrial {
                guard observed>=item.posted,observed<=decoded.updated+600 else{throw CocoaError(.fileReadCorruptFile)}
            }
            if let metrics=item.snapshot {
                guard item.observedTrial != nil,metrics.count<=24,
                      metrics.values.allSatisfy({$0.count<=24 && $0.range(of:"^[0-9.,:% dhms]+$",options:.regularExpression) != nil}) else{throw CocoaError(.fileReadCorruptFile)}
            }
        }
        return decoded
    }
    static func load()->Self? {
        [local,Bundle.main.url(forResource:"CreatorIndex",withExtension:"json")].compactMap{$0}.compactMap{url in
            try? verified(Data(contentsOf:url))
        }.max{a,b in
            if a.classified != b.classified {return !a.classified}
            return a.updated<b.updated
        }
    }
    // A legacy file without publication flags must not displace the classified index.
    var firstHome:CreatorClip? {items.lazy.filter{$0.inHome && $0.cover != nil}.max{$0.posted<$1.posted}}
    var classified:Bool {items.contains{$0.sharedToFeed != nil}}
    static func order(publicCodes:[String],saved:[String],first:String?)->[String] {
        var seen=Set<String>()
        let combined=(publicCodes+saved).filter{seen.insert($0).inserted}
        guard let first,seen.contains(first) else{return combined}
        return [first]+combined.filter{$0 != first}
    }
    func publications(days:Int)->[DashboardSample] {
        let cal=Calendar.current
        let end=cal.startOfDay(for:Date(timeIntervalSince1970:updated))
        guard let start=cal.date(byAdding:.day,value:1-days,to:end),
              let earliest=items.map(\.date).min(),earliest<start else{return []}
        let grouped=Dictionary(grouping:items,by:{cal.startOfDay(for:$0.date)})
        return (0..<days).compactMap{index in
            guard let date=cal.date(byAdding:.day,value:index,to:start) else{return nil}
            return DashboardSample(day:date,counts:["published":grouped[date]?.count ?? 0])
        }
    }
}

struct AccountHit:Identifiable,Codable,Equatable {
    let id:String
    let name:String
    let picture:URL?
    let verified:Bool?
    init(id:String,name:String,picture:URL?,verified:Bool?=nil){
        self.verified=verified
        self.id=id.lowercased()
        self.name=String(name.prefix(65))
        self.picture=picture.flatMap{PersonalSurface.media($0.absoluteString)}
    }
}

enum SearchSection:String,CaseIterable,Identifiable {
    case profiles="Profiles",audio="Audio",tags="Tags"
    var id:String{rawValue}
    static func keywordURL(_ term:String)->URL?{
        guard !term.isEmpty,term.count<=64 else{return nil}
        var c=URLComponents(string:"https://www.instagram.com/explore/search/keyword/")
        c?.queryItems=[URLQueryItem(name:"q",value:term),URLQueryItem(name:"hl",value:"en")]
        return c?.url
    }
    func term(_ raw:String)->String {
        let text=AccountLookup.term(raw)
        guard self == .tags else{return text}
        let tag=text.filter{!$0.isWhitespace && $0 != "#"}
        return tag.isEmpty ? "":"#"+tag
    }
}
struct SearchVisit:Identifiable,Codable,Equatable{
    let text:String?
    let account:AccountHit?
    var id:String{text.map{"q:"+$0} ?? "u:"+(account?.id ?? "")}
    static func account(_ item:AccountHit)->Self {Self(text:nil,account:item)}
    static func unique(_ list:[Self])->[Self]{
        var ids=Set<String>()
        return list.compactMap{row in
            guard ids.count<30 else{return nil}
            let hit=row.account.flatMap{SearchHistory.unique([$0]).first}
            let text=row.text.map(AccountLookup.term)
            guard text?.isEmpty != true,text != nil || hit != nil else{return nil}
            let result=Self(text:text,account:hit)
            return ids.insert(result.id).inserted ? result:nil
        }
    }
}
struct SearchResource:Identifiable,Equatable{
    let id:String
    let title:String
    let subtitle:String
    let image:URL?
    let section:SearchSection
    var url:URL?{id.hasPrefix("label:") ? nil:Route.home.appendingPathComponent(id)}
    static func tag(_ raw:String)->String?{
        let value=String(SearchSection.tags.term(raw).dropFirst())
        guard value.range(of:#"^[\p{L}\p{N}\p{M}_]{1,100}$"#,options:.regularExpression) != nil else{return nil}
        return value
    }
    init?(_ row:[String],section:SearchSection,term:String){
        guard row.count==4,!term.isEmpty,section != .profiles,row[0].utf8.count<512,
              let path=row[0].removingPercentEncoding else{return nil}
        let text=row[1].trimmingCharacters(in:.whitespacesAndNewlines)
        let note=String(row[2].prefix(120))
        if section == .audio {
            guard path.isEmpty || path.range(of:#"^/reels?/audio/[0-9]{1,30}/?$"#,options:.regularExpression) != nil,
                  !text.isEmpty,AccountLookup.textMatch(text+" "+note,term) else{return nil}
            title=String(text.prefix(100))
        }else{
            guard path.range(of:#"^/explore/tags/[\p{L}\p{N}\p{M}_]{1,100}/?$"#,options:.regularExpression) != nil,
                  let tag=path.split(separator:"/").last,let query=Self.tag(term),
                  AccountLookup.textMatch(String(tag),query) else{return nil}
            title="#"+tag
        }
        id=path.isEmpty ? "label:"+title+"|"+note:String(path.dropFirst()).trimmingCharacters(in:CharacterSet(charactersIn:"/"))+"/"
        subtitle=note;image=PersonalSurface.media(row[3]);self.section=section
    }
    // Only inspect results matching the current field or explicitly submitted Instagram search.
    static let script = #"""
    if(location.origin!=='https://www.instagram.com'||!/^\/(explore|search)(\/|$)/.test(location.pathname)||!term)return [];
    const clean=s=>(s||'').replace(/[\u200b-\u200f\u202a-\u202e\u2066-\u2069\ufeff]/g,'').trim();
    const field=[...document.querySelectorAll('input')].find(n=>clean(n.value)===term&&n.getBoundingClientRect().width>0&&['text','search'].includes(n.type));
    const submitted=/^\/explore\/search\/keyword\/?$/.test(location.pathname)&&new URLSearchParams(location.search).get('q')===term;
    if(!field&&!submitted)return [];
    const wanted=audio?/^(audio|sounds|music|אודיו|צלילים|מוזיקה|שמע)$/i:/^(tags|hashtags|תגיות|האשטגים|תגיות נושא)$/i;
    const tab=[...document.querySelectorAll('[role="tab"],[role="tablist"] button')].find(t=>wanted.test(clean(t.textContent))&&t.getBoundingClientRect().width>0);
    if(tab&&tab.getAttribute('aria-selected')!=='true'&&tab.dataset.qgSelected!==term){
        tab.dataset.qgSelected=term;tab.click();return [];
    }
    const active=tab&&(tab.getAttribute('aria-selected')==='true'||(tab.dataset.qgSelected===term&&!tab.hasAttribute('aria-selected')));
    const rows=[],seen=new Set();
    const picture=n=>{const img=n.querySelector('img');return img?.currentSrc||img?.src||''};
    const lines=n=>clean(n.innerText||n.getAttribute('aria-label')).split(/\n+/).map(clean).filter(Boolean);
    const valid=n=>{
        if(n.closest('article,footer,[data-quiet-dock]')||n.querySelector('video'))return false;
        const r=n.getBoundingClientRect();return r.width>0&&r.height>0&&r.height<=180;
    };
    function add(path,list,n){
        const label=list[0]||'',key=path||list.join(' ');
        if(!key||seen.has(key)||rows.length>=60)return;
        seen.add(key);rows.push([path,label,list.slice(1,4).join(' · '),picture(n)]);
    }
    for(const a of document.querySelectorAll('a[href]')){
        if(a.origin!==location.origin||!valid(a))continue;
        let path=a.pathname;
        if(!audio && /^\/explore\/search\/keyword\/?$/.test(path)){
            const hash=new URLSearchParams(a.search).get('q');
            if(!hash||!hash.startsWith('#'))continue;
            path='/explore/tags/'+encodeURIComponent(hash.slice(1))+'/';
        }
        if(!(audio?/^\/reels?\/audio\/\d+\/?$/:/^\/explore\/tags\/[^/]+\/?$/).test(path))continue;
        add(path,lines(a),a);
    }
    const nodes=document.querySelectorAll('[role="option"],[role="listbox"] [role="button"],[role="dialog"] [role="button"],[role="tabpanel"] [role="button"],[role="search"] [role="button"],main [role="button"]');
    for(const n of nodes){
        if(!valid(n)||n.closest('a[href]')||n.querySelector('a[href],input'))continue;
        const list=lines(n),label=list[0]||'';
        if(!audio){
            const name=list.find(x=>/^#[^\s#]+$/.test(x));
            if(!name||(!active&&!list.some(x=>/\bposts?\b|פוסטים|פרסומים/i.test(x))))continue;
            add('/explore/tags/'+encodeURIComponent(name.slice(1))+'/',[name,...list.filter(x=>x!==name)],n);
        }else if(active&&label&&list.length>1&&!label.startsWith('#')&&!list.some(x=>/followers|עוקבים/i.test(x))){
            add('',list,n);
        }
    }
    return rows;
    """#
}
struct SearchHistory {
    private let file:URL
    init?(profile:String,folder:URL=CreatorIndex.local.deletingLastPathComponent()){
        guard let hash=DashboardSeries.owner(profile) else{return nil}
        file=folder.appendingPathComponent("SearchHistory",isDirectory:true).appendingPathComponent(hash+".json")
    }
    static func unique(_ entries:[AccountHit],limit:Int=30)->[AccountHit] {
        var ids=Set<String>()
        return entries.compactMap { hit in
            guard ids.count<limit,PersonalSurface.account(hit.id) != nil,ids.insert(hit.id.lowercased()).inserted else{return nil}
            return AccountHit(id:hit.id,name:hit.name,picture:hit.picture,verified:hit.verified)
        }
    }
    func load()->[AccountHit]? {loadVisits()?.compactMap(\.account)}
    func loadVisits()->[SearchVisit]? {
        guard let data=try? Data(contentsOf:file),data.count<500_000 else{return nil}
        let decoder=JSONDecoder()
        if let hits=try? decoder.decode([AccountHit].self,from:data){return Self.unique(hits).map(SearchVisit.account)}
        guard let visits=try? decoder.decode([SearchVisit].self,from:data) else{return nil}
        return SearchVisit.unique(visits)
    }
    func save(_ items:[AccountHit]) throws {try saveVisits(items.map(SearchVisit.account))}
    func saveVisits(_ items:[SearchVisit])throws{
        var directory=file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        var flags=URLResourceValues();flags.isExcludedFromBackup=true
        try? directory.setResourceValues(flags)
        try JSONEncoder().encode(SearchVisit.unique(items)).write(to:file,options:[.atomic,.completeFileProtection])
    }
}

// One per search screen. Neither misses nor raw keystrokes are persisted.
struct SearchMemo {
    private var records=[(query:String,at:TimeInterval,rows:[AccountHit])]()
    mutating func insert(_ hits:[AccountHit],for query:String,now:TimeInterval=ProcessInfo.processInfo.systemUptime){
        guard !hits.isEmpty,!query.isEmpty else{return}
        records.removeAll{$0.query==query || now-$0.at>=45}
        if records.count>=16 {records.removeFirst()}
        records.append((query,now,Array(hits.prefix(120))))
    }
    func hits(for query:String,now:TimeInterval=ProcessInfo.processInfo.systemUptime)->[AccountHit]?{
        records.last{$0.query==query && now >= $0.at && now-$0.at<45}?.rows
    }
}

enum AccountLookup {
    // Format only an explicit follower label, never other numbers in a display name.
    static func subtitle(_ name:String,followers:String)->String {
        let words=name.components(separatedBy:"·")
        let tail=words.last?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        let marker=#"(?i)^\s*[\d.,]+(?:\s*(?:[kmb]|אלף|מיליון|מיליארד))?\s+(?:followers?|עוקבים)\s*$"#
        let embedded=tail.range(of:marker,options:.regularExpression) != nil
        let title=embedded ? words.dropLast().joined(separator:"·").trimmingCharacters(in:.whitespacesAndNewlines):name
        var count=embedded ? tail:followers
        if count.range(of:marker,options:.regularExpression)==nil {return name}
        for (unit,abbr) in [("אלף","K"),("מיליון","M"),("מיליארד","B")] {
            count=count.replacingOccurrences(of:"\\s*"+unit,with:abbr,options:.regularExpression)
        }
        count=count.replacingOccurrences(of:"עוקבים",with:"followers")
        return [title,count].filter{!$0.isEmpty}.joined(separator:" · ")
    }
    static func term(_ raw:String)->String {
        var text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if text.hasPrefix("@"){text.removeFirst()}
        return String(text.split(whereSeparator:{$0.isWhitespace}).joined(separator:" ").prefix(64)).lowercased()
    }
    // Match Hebrew titles with and without niqqud, directional marks, separators or punctuation.
    static let profileLimit=30
    static func clean(_ value:String)->String{
        value.folding(options:[.diacriticInsensitive,.caseInsensitive],locale:Locale(identifier:"he_IL"))
            .replacingOccurrences(of:#"[\u0591-\u05BD\u05BF\u05C1\u05C2\u05C4\u05C5\u05C7\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]"#,with:"",options:.regularExpression)
    }
    static func fingerprint(_ value:String)->String{
        clean(value).filter{$0.isLetter || $0.isNumber}
    }
    static func textMatch(_ text:String,_ term:String)->Bool {
        let normalized=clean(text),words=clean(term).split(whereSeparator:{$0.isWhitespace})
        guard !words.isEmpty else{return false}
        if words.allSatisfy({normalized.contains($0)}){return true}
        let key=fingerprint(term)
        return key.count>=2 && fingerprint(text).contains(key)
    }
    static func matches(_ hit:AccountHit,_ term:String)->Bool {
        textMatch(hit.id+" "+hit.name,term)
    }
    static func profiles(_ fresh:[AccountHit],_ recent:[AccountHit],term:String)->[AccountHit]{
        Array(combined(fresh,recent,term:term).prefix(profileLimit))
    }
    static func combined(_ fresh:[AccountHit],_ recent:[AccountHit],term:String)->[AccountHit] {
        let matches=SearchHistory.unique((fresh+recent).filter{Self.matches($0,term)},limit:120)
        return matches.filter{$0.id==term}+matches.filter{$0.id != term}
    }

    static let nextPage = #"""
    if(location.origin!=='https://www.instagram.com'||!/^\/(explore|search)(\/|$)/.test(location.pathname)||!term)return false;
    const field=[...document.querySelectorAll('input[type=search],input[type=text],input:not([type])')].find(n=>n.value===term && n.getBoundingClientRect().width>0);
    if(!field)return false;
    const root=field.closest('[role="dialog"],[role="search"],main')||document;
    const more=[...root.querySelectorAll('button,[role="button"],a[href]')].find(n=>{
        if(n.closest('article,footer,nav,[data-quiet-dock]')||!n.getBoundingClientRect().width||n.dataset.qgMore===term)return false;
        if(n.tagName==='A'&&(n.origin!==location.origin||!/^\/(explore|search)\//.test(n.pathname)))return false;
        return /^(show more accounts|see all accounts|more profiles|show more profiles|הצג חשבונות נוספים|כל החשבונות)$/i.test(n.innerText.trim());
    });
    if(more){more.dataset.qgMore=term;more.click();return true}
    const matches=[...document.querySelectorAll('a[href]')].filter(a=>a.origin===location.origin && !a.closest('article,footer,[data-quiet-dock]')&&known.includes(a.pathname.split('/')[1]?.toLowerCase())&&a.getBoundingClientRect().width>74);
    const last=matches.at(-1);
    if(!last)return false;
    for(let list=last.parentElement;list && list!==document.body;list=list.parentElement){
        if(list.scrollHeight>list.clientHeight+4 && /auto|scroll/.test(getComputedStyle(list).overflowY)){
            list.scrollTo({top:list.scrollHeight,behavior:'instant'});return true;
        }
    }
    last.scrollIntoView({block:'end'});return true;
    """#
    // Use the rendered Instagram search box and its profile links. No private endpoints.
    static let script = #"""
    if(location.origin!=='https://www.instagram.com'||!/^\/(explore|search)(\/|$)/.test(location.pathname)||!term)return {state:'waiting'};
    const label=/search|חיפוש|חפש|חפשי|חיפשת/i;
    const fields=()=>Array.from(document.querySelectorAll('input')).filter(el=>
      ['text','search'].includes(el.type)&&!el.disabled&&!el.readOnly&&!el.closest('form[action*="login"]')&&
      (el.type==='search'||label.test([el.placeholder,el.getAttribute('aria-label')].join(' ')))&&
      el.getBoundingClientRect().width>0);
    const candidates=fields();
    const field=candidates.find(el=>el===document.activeElement)||candidates[0];
    if(!field){
      const opener=Array.from(document.querySelectorAll('main button,main [role="button"],header button,header [role="button"]')).find(el=>
        !el.closest('article,aside') && /^(search|חיפוש|חפש\/י)$/i.test((el.getAttribute('aria-label')||el.textContent).trim()));
      if(opener&&!opener.hasAttribute('data-qg-requested')){
        opener.setAttribute('data-qg-requested','');opener.click();
      }
      return {state:'waiting'};
    }
    if(!field.hasAttribute('data-qg-open')){
      field.setAttribute('data-qg-open','');
      field.focus({preventScroll:true});
      field.click();
      if(document.activeElement!==field)field.dispatchEvent(new FocusEvent('focusin',{bubbles:true}));
      return {state:'opening'};
    }
    if(field.value!==term){
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(field,term);
      field.dispatchEvent(new InputEvent('input',{bubbles:true,composed:true,data:term,inputType:'insertText'}));
      field.dispatchEvent(new Event('change',{bubbles:true}));
      return {state:'typing'};
    }
    const rows=[],seen=new Set();
    const clean=s=>(s||'').replace(/[\u200b\u200e\u200f\u2066-\u2069]/g,'').trim();
    const root=field.closest('main,[role="dialog"],[role="search"]');
    const scopes=[root, ...document.querySelectorAll('[role="listbox"],[role="dialog"]'),document.body].filter(Boolean);
    for(const scope of scopes){
      for(const a of scope.querySelectorAll('a[href]')){
        if(a.origin!==location.origin || a.closest('article,footer,[data-quiet-dock]') || !/^\/[\w.]{1,30}\/?$/.test(a.pathname))continue;
        const id=a.pathname.split('/')[1].toLowerCase(),r=a.getBoundingClientRect();
        if(seen.has(id)||r.width<30||r.height<16||r.height>180||a.querySelector('video'))continue;
        const text=clean(a.innerText||a.textContent);
        if(!text.toLowerCase().includes(id))continue;
        const img=a.querySelector('img');
        const parts=[...a.querySelectorAll('span')].filter(n=>!n.childElementCount).map(n=>clean(n.textContent));
        const name=parts.find(s=>s&&s.toLowerCase()!==id&&!/^(verified|מאומת|follow|מעקב)$/i.test(s))||text.split('\n').map(clean).find(s=>s&&s.toLowerCase()!==id)||'';
        const badge=a.querySelector('svg[aria-label="Verified" i],svg[aria-label="מאומת"],svg[aria-label="חשבון מאומת"]');
        rows.push([id,name,img?.currentSrc||img?.src||'',badge?'1':'0']);
        seen.add(id);
        if(rows.length===120)break;
      }
      if(rows.length>=120)break;
    }
    return {state:'results',rows};
    """#
}

enum LoadLayout:Equatable {
    case home,profile,inbox,chat,post,reel,feedRow,accounts,insights
    init?(_ url:URL?) {
        guard let url,!Route.isSignIn(url),Route(url) != .external,Route(url) != .feed else{return nil}
        if case .reel=Route(url) {self = .reel;return}
        let parts=url.path.lowercased().split(separator:"/")
        switch parts.first {
        case nil:self = .home
        case "direct": self = parts.dropFirst().first=="t" ? .chat:.inbox
        case "p","tv":self = .post
        case "search","explore","stories","create","accounts","auth","privacy","consent","challenge","checkpoint","notifications","activity","oauth","login","signup","settings","business":return nil
        default:
            guard parts.count==1 || parts.dropFirst().first=="reels" else{return nil}
            self = .profile
        }
    }
}

struct ProfileStory:Identifiable,Equatable {
    let id:String
    let profile:URL
    var url:URL {Route.home.appendingPathComponent("stories").appendingPathComponent(id,isDirectory:true)}
    init?(_ name:String) {
        guard name.range(of:"^[a-zA-Z0-9._]{1,30}$",options:.regularExpression) != nil,
              let account=PersonalSurface.account(name),
              !["highlights","create","archive","locations","tags","live","music"].contains(name.lowercased()) else{return nil}
        id=name.lowercased();profile=account
    }
    func contains(_ url:URL)->Bool {
        guard Route(url) == .page,url.host=="www.instagram.com" else{return false}
        let path=url.path.lowercased().split(separator:"/").map(String.init)
        guard path.prefix(2).elementsEqual(["stories",id]) else{return false}
        return path.count==2 || (path.count==3 && path[2].allSatisfy(\.isNumber))
    }
    // The public story ID in a permalink differs from the Graph media ID.
    // Never share a media URL, a tracking query, or a link to another owner.
    func canonicalStory(_ raw:String?)->URL? {
        guard let raw,let parsed=URL(string:raw),Route(parsed) == .page,parsed.port==nil,
              ["www.instagram.com","instagram.com","m.instagram.com"].contains(parsed.host?.lowercased() ?? ""),
              parsed.path.lowercased().split(separator:"/").map(String.init)==["stories",id,parsed.lastPathComponent],
              isStoryID(parsed.lastPathComponent) else{return nil}
        return url.appendingPathComponent(parsed.lastPathComponent,isDirectory:true)
    }
    private func isStoryID(_ s:String)->Bool {
        !s.isEmpty && s.utf8.count<=40 && s.utf8.allSatisfy{(48...57).contains($0)}
    }
    // The feed can be cached. Only the live navigation account can open a story.
    static func homeTarget(path:String, displayed:String) -> ProfileStory? {
        guard let url=DockItem.profile.destination(path),let story=ProfileStory(url.lastPathComponent),
              displayed.isEmpty || story.id==displayed.lowercased() else{return nil}
        return story
    }
    static let followers = #"""
    if(location.origin!=='https://www.instagram.com'||location.pathname.toLowerCase().replace(/\/+$/,'')!=='/'+owner)return '';
    const header=document.querySelector('main header,[role="main"] header');
    if(!header)return '';
    for(const el of header.querySelectorAll('a[href],li')){
        if(el.tagName==='A' && (el.origin!==location.origin||el.pathname.toLowerCase().replace(/\/+$/,'')!=='/'+owner+'/followers'))continue;
        const value=(el.innerText||'').trim().replace(/\s+/g,' ');
        if(/^[\d,.]+[KMB]?\s+(?:followers?|עוקבים)$/i.test(value) && value.length<32)return value;
    }
    return '';
    """#
    // Inspect only the main profile portrait. A highlight or a profile editor
    // is not evidence of a current story. Do not follow any links here.
    static let atEnd = #"""
    if(location.origin!=='https://www.instagram.com'||location.pathname.split('/').filter(Boolean)[1]?.toLowerCase()!==owner||!location.pathname.startsWith('/stories/')||document.hidden)return false;
    const media=[...document.querySelectorAll('video,img')].find(n=>{
        const r=n.getBoundingClientRect();
        return r.width>innerWidth*.48 && r.height>innerHeight*.4 && r.left<innerWidth/2 && r.right>innerWidth/2 &&
            (n.tagName==='VIDEO' ? n.readyState>=2 : n.complete && n.naturalWidth>0)
    });
    if(!media)return false;
    const box=media.getBoundingClientRect();
    const bars=[...document.querySelectorAll('[role=progressbar],progress')].filter(n=>{
        const r=n.getBoundingClientRect();return r.width>4 && r.height>0 && r.height<10 && r.bottom>0 && r.top<Math.max(110,box.top+65)
    });
    if(bars.length){
        const seen=n=>Number(n.getAttribute('aria-valuenow')??n.value??0)>0;
        return bars.every(seen);
    }
    // A progress strip has one thin track per slide, with a moving inner fill.
    for (const n of document.querySelectorAll('div > div:first-child')){
        const b=n.getBoundingClientRect();
        if(b.width<6||b.height<1||b.height>5||b.top<0||b.top>Math.max(100,box.top+50))continue;
        const parent=n.parentElement, bounds=parent.getBoundingClientRect();
        if(bounds.width<box.width*.80 || bounds.height>16 || bounds.height<1)continue;
        const tracks=[...parent.children];
        if(!tracks.every(t=>t.childElementCount>0 && Math.abs(t.getBoundingClientRect().height-b.height)<1.5))continue;
        return tracks.every(t=>{
            const r=t.getBoundingClientRect(),f=t.firstElementChild.getBoundingClientRect();
            return Math.min(f.right,r.right)-Math.max(f.left,r.left)>1;
        });
    }
    return false;
    """#
    static let inspect = #"""
    if(location.origin!=='https://www.instagram.com'||location.pathname.toLowerCase().replace(/\/+$/,'')!=='/'+owner)return 'wait';
    const header=document.querySelector('main header,[role="main"] header');
    if(!header)return 'wait';
    const img=Array.from(header.querySelectorAll('img')).find(i=>{
      if(i.closest('a[href*="/stories/highlights/"],[role="dialog"]'))return false;
      const b=i.getBoundingClientRect();
      return b.width>=60 && b.width<=230 && Math.abs(b.width-b.height)<=5;
    });
    if(!img)return 'wait';
    function ringState(){
        const target=img.closest('button,[role="button"],a');
        if(!target)return 'active';
        const info=[target.getAttribute?.('aria-label'),target.getAttribute?.('title')].join(' ');
        if(/(?:already seen|story viewed|already viewed|כבר צפית|נצפה כבר)/i.test(info))return 'seen';
        for(const c of target.querySelectorAll?.('canvas')||[]){
            if(!c.width||!c.height)continue;
            try{
                const ctx=c.getContext('2d');if(!ctx)continue;
                const data=ctx.getImageData(0,0,c.width,c.height).data;
                let gray=0,colored=0;
                for(let j=0;j<64;j++){
                    const angle=j*Math.PI/32;
                    for(let d=0;d<.065;d+=.006){
                        const x=Math.floor(c.width*(.5+(.499-d)*Math.cos(angle))),y=Math.floor(c.height*(.5+(.499-d)*Math.sin(angle)));
                        const i=(y*c.width+x)*4;
                        if(data[i+3]<80)continue;
                        const r=data[i],g=data[i+1],b=data[i+2];
                        if(Math.max(r,g,b)-Math.min(r,g,b)>28)colored++;
                        else if(r>18&&r<247)gray++;
                    }
                }
                if(gray>42 && colored<3)return 'seen';
            }catch{}
        }
        return 'active';
    }
    const direct=img.closest('a[href*="/stories/"]');
    if(direct && direct.origin===location.origin && direct.pathname.toLowerCase().split('/').filter(Boolean)[1]===owner)return ringState();
    const button=img.closest('button,[role="button"]');
    if(!button||button.disabled||button.getAttribute('aria-disabled')==='true')return 'plain';
    const label=[button.getAttribute('aria-label'),img.alt].join(' ');
    if(/change profile photo|edit profile|שינוי תמונת|עריכת פרופיל/i.test(label))return 'plain';
    if(/view (?:.+['’]s )?story|watch story|צפייה בסטורי/i.test(label))return ringState();
    const face=img.getBoundingClientRect();
    for(const ring of button.querySelectorAll('canvas')){
      const r=ring.getBoundingClientRect();
      if(r.width>face.width+1 && r.width<face.width*1.35 && Math.abs(r.width-r.height)<5 &&
         Math.abs(r.left+r.width/2-face.left-face.width/2)<6 &&
         Math.abs(r.top+r.height/2-face.top-face.height/2)<6)return ringState();
    }
    return 'plain';
    """#
}

struct ReelRef:Identifiable, Equatable {
    let code:String
    var id:String{code}
    var url:URL {Route.home.appendingPathComponent("reel").appendingPathComponent(code,isDirectory:true)}
    init?(_ raw:String){
        guard raw.range(of:"^[A-Za-z0-9_-]{4,40}$",options:.regularExpression) != nil,
              !["create","explore","audio","trending","topics","videos"].contains(raw.lowercased()) else{return nil}
        code=raw
    }
    init?(url:URL?){
        guard let url,Route(url) != .external,url.host=="www.instagram.com" else{return nil}
        var p=url.path.split(separator:"/").map(String.init)
        if p.count==3 && p[0].lowercased()==Route.creator {p.removeFirst()}
        guard p.count==2,["reel","p","reels"].contains(p[0]) else{return nil}
        self.init(p[1])
    }
    static func report(_ url:URL)->Bool {
        guard Route(url) == .page,url.host=="www.instagram.com" else{return false}
        let p=url.path.split(separator:"/").map(String.init)
        return p.count==3 && p[0]=="insights" && ["media","reel","post"].contains(p[1]) && p[2].range(of:"^[0-9A-Za-z_-]{4,40}$",options:.regularExpression) != nil
    }
}

enum ReelReader {
    // Only the rendered insights panel associated with the open media.
    static let parse = #"""
    function extract(text){
      const lines=text.split(/\n/).map(x=>x.replace(/[\u200e\u200f\u2066-\u2069]/g,'').replace(/\s+/g,' ').trim()).filter(Boolean);
      const keys={
        views:['views','plays','צפיות','הפעלות'],viewers:['viewers','צופים'],reach:['accounts reached','חשבונות שנחשפו','תפוצה','חשבונות שהגעת אליהם'],
        interactions:['interactions','אינטראקציות'],active:['accounts engaged','חשבונות שיצרו אינטראקציה'],
        visits:['profile visits','ביקורים בפרופיל'],follows:['follows','new followers','התחלות מעקב','עוקבים חדשים'],
        likes:['likes','likes and reactions','לייקים','סימוני לייק','סימוני אהבתי','סימוני ״אהבתי״'],comments:['comments','תגובות'],
        shares:['shares','שיתופים'],saves:['saves','saved','שמירות'],reposts:['reposts','פרסומים מחדש'],
        skipRate:['skip rate','שיעור דילוגים','שיעור הדילוגים'],shareRate:['share rate','שיעור שיתופים','שיעור השיתופים'],
        likeRate:['like rate','שיעור לייקים','שיעור הלייקים'],saveRate:['save rate','שיעור שמירות','שיעור השמירות'],
        time:['watch time','זמן צפייה'],average:['average watch time','זמן צפייה ממוצע'],
        followers:['followers','עוקבים'],others:['non-followers','non followers','אנשים שאינם עוקבים','לא עוקבים'],
        women:['women','female','נשים'],men:['men','male','גברים'],facebook:['facebook'],instagram:['instagram']
      };
      for(const age of ['13-17','18-24','25-34','35-44','45-54','55-64','65+'])keys[age]=[age];
      const out={},number=/^(?:\d{1,3}(?:,\d{3})+|\d+)(?:[.,]\d+)?[KMB]?$/i,pct=/^(?:100(?:\.0+)?|[0-9]{1,2}(?:[.,]\d+)?)%$/;
      let group='',network='';
      for(let i=0;i<lines.length;i++){
        const label=lines[i].toLowerCase().replace(/[–—]/g,'-').replace(/:$/,'');
        const key=Object.keys(keys).find(k=>keys[k].includes(label));
        if(!key)continue;
        if(key==='facebook' && out.views && lines[i+1]?.toLowerCase()==='views')network='facebook';
        if(network==='facebook'){
          if(key==='views' && number.test(lines[i+1]||''))out.facebook=lines[i+1];
          continue;
        }
        if(['views','interactions','reach','active'].includes(key))group=key;
        const value=lines[i+1]||'';
        if(key.endsWith('Rate')||['followers','others','men','women'].includes(key)||/^\d/.test(key)){
          if(pct.test(value) && (!['followers','others'].includes(key)||group==='views'||!group))out[key]??=value;
        }else if(key==='time'||key==='average'){
          if(/^(?:\d+(?:\.\d+)?\s*(?:d|h|m|s|sec|שנ׳|ש׳|דק׳)\s*){1,4}$/i.test(value)||/^\d{1,3}:\d\d(?::\d\d)?$/.test(value))out[key]=value;
        }else if(number.test(value) && (!['instagram','facebook'].includes(key)||group==='views'))out[key]??=value;
      }
      return out;
    }
    """#
    static let read = parse + #"""
    const root='https://www.instagram.com';
    if(location.origin!==root)return {};
    const path=location.pathname.split('/').filter(Boolean);
    const ready=n=>n&&n.getBoundingClientRect().height>0&&getComputedStyle(n).visibility!=='hidden';
    const dialogs=[...document.querySelectorAll('[role=dialog],dialog[open]')].filter(ready);
    const reportPath=/^\/insights\/(?:media|reel|post)\/[\w-]+\/?$/.test(location.pathname);
    if(reportPath && !window.qgOpenedMetrics && !opened)return {};
    if(!reportPath && (path.at(-1)!==code || !['reel','p','reels'].includes(path.at(-2))))return {};
    const action=/^(view insights|view more insights|trial reel insights|reel insights|post insights|see insights|הצגת נתוני שימוש|הצגת נתוני השימוש|צפייה בנתוני שימוש|הצגת תובנות)$/i;
    const panel=reportPath ? (document.querySelector('main,[role=main]')||document.body):dialogs.find(d=>/^(trial reel insights|reel insights|post insights|נתוני שימוש)/im.test(d.innerText));
    if(panel && (reportPath || panel.innerText.length<2500)){
      const data=extract(panel.innerText);
      return {data,shape:panel.innerText.split('\n').length.toString(),stage:'report'};
    }
    if(!reportPath && !window.qgOpenedMetrics){
      const node=[...document.querySelectorAll('a,button,[role=button],span')].find(n=>ready(n)&&action.test((n.innerText||'').trim()));
      const c=node?.closest('a,button,[role=button]')||node;
      if(c && (!c.href || (c.origin===root && /^\/insights\/(media|reel|post)\//.test(c.pathname)))){
        const container=c.closest('article')||document.querySelector('main article')||c.closest('main');
        const ownedVideo=!!(container?.querySelector('video') && [...container.querySelectorAll('a[href]')].some(a=>
          a.origin===root && a.pathname.toLowerCase().replace(/\/+$/,'')==='/'+owner && (a.innerText||'').trim().toLowerCase()===owner));
        window.qgOpenedMetrics=true;c.click();return {stage:'opened',ownedVideo};
      }
    }
    return {stage:reportPath?'report-loading':window.qgOpenedMetrics?'waiting':'media'};
    """#
}


struct ActivityRoute:Identifiable {
    let url:URL
    let account:String?
    var id:String{url.absoluteString}
    static let paths=["/accounts/activity","/notifications","/activity"]
    static func accepts(_ url:URL?)->Bool{
        guard let url,Route(url) == .page,url.host=="www.instagram.com" else{return false}
        return paths.contains(url.path)
    }
    init(path:String,account:String?){
        let dest=Self.paths.contains(path) ? path:"/accounts/activity"
        url=Route.home.appendingPathComponent(String(dest.dropFirst()),isDirectory:true)
            .appending(queryItems:[URLQueryItem(name:"hl",value:"en")])
        self.account=account.flatMap{PersonalSurface.account($0)?.lastPathComponent}
    }
}
enum ActivityFilter {
    static let names=["All","People you follow","Comments","Follows","Tags & mentions","Likes","Milestones"]
    static let rules = #"""
    function matches(text,tab){
        switch(tab){
        case 0:return true;
        case 1:return /(?:^|\n)(following|במעקב|עוקב|במעקב שלך)(\n|$)/im.test(text);
        case 2:return /comment|replied|הגיב|תגובה|תגובות|השיב/i.test(text);
        case 3:return /started following|follow request|requested to follow|התחיל[הו]? לעקוב|בקשת מעקב|ביקש[הו]? לעקוב/i.test(text);
        case 4:return /mentioned|tagged|תי[י]?ג|תיוג|הזכיר|אזכור/i.test(text);
        case 5:return /\bliked\b|likes on|אהב|לייק|סימ[ןנ].{0,35}אהבתי/i.test(text);
        case 6:return /milestone|got over|celebrate|reached|צפיות|הגיע ל/i.test(text);
        default:return false;
        }
    }
    """#
    // Preserve original profile, reply and follow actions. No alert text
    // or personal identifiers leave the signed-in page.
    static let style = rules + #"""
    if(location.origin!=='https://www.instagram.com'||!/^\/(accounts\/activity|activity|notifications)\/?$/.test(location.pathname))return 'away';
    const root=document.querySelector('main,[role=main]')||document.body;
    if(!root)return 'loading';
    const clean=n=>(n.innerText||n.textContent||'').trim();
    if(!document.getElementById('qg-activity')){
        const style=document.createElement('style');style.id='qg-activity';
        style.textContent=`
        html[data-qga] [data-qga-hide]{display:none!important}
        html[data-qga] [data-qga-title]{font:700 16px -apple-system,sans-serif!important;line-height:22px!important;margin:12px 0 6px!important}
        html[data-qga] [data-qga-row]{min-height:70px!important;box-sizing:border-box!important}
        html[data-qga] [data-qga-row] span{font-family:-apple-system,sans-serif!important;font-size:14px!important;line-height:17px!important}
        html[data-qga] [data-qga-row] time{font-size:12px!important;color:#73767c!important}
        html[data-qga] [data-qga-row] img{object-fit:cover!important}
        html[data-qga] [data-qga-row] :is(button,[role=button]){border-radius:9px!important}
        html[data-qga] [data-qga-row] a[href*="/reel/"] img{border-radius:7px!important}
        html[data-qga] [data-quiet-dock]{display:none!important}
        `;
        document.head.appendChild(style);
    }
    document.documentElement.setAttribute('data-qga','');
    const labels=/^(featured|today|yesterday|this week|this month|earlier|new|older|last [0-9]+ days|previous [0-9]+ days|היום|אתמול|השבוע|החודש|מוקדם יותר|חדש|מומלצים)$/i;
    const title=/^(notifications|activity|התראות|פעילות)$/i;
    const known=/liked|comment|follow|mentioned|tagged|replied|your reel|your story|your post|views|עוקב|לעקוב|לייק|אהב|הגיב|תי[י]?ג|צפיות|הזכיר/i;
    const visited=new Set(), headings=new Set();
    for(const n of document.querySelectorAll('[data-qga-hide]'))n.removeAttribute('data-qga-hide');
    for(const h of document.querySelectorAll('h1,h2,h3,h4,[role=heading],header,[role=banner]')){
        const text=clean(h);
        if(title.test(text)){
            const bar=h.closest('header,[role=banner]')||h;
            if(bar.getBoundingClientRect().height<=90)bar.setAttribute('data-qga-hide','');
        }else if(labels.test(text)){h.setAttribute('data-qga-title','');headings.add(h)}
    }
    for(const seed of root.querySelectorAll('time,img,a[href*="/reel/"],a[href*="/p/"],[role=listitem],li')){
        if(seed.closest('header,footer,nav,[role=dialog],[data-quiet-dock]'))continue;
        let n=seed;
        for(let i=0;n&&n!==root&&i<14;i++,n=n.parentElement){
            const box=n.getBoundingClientRect();
            if(box.height>195)break;
            if(box.width<innerWidth*.72||box.height<34)continue;
            const text=clean(n);
            if(text.length<4||text.length>950||(!known.test(text)&&!n.querySelector('time')))continue;
            if(n.querySelectorAll('time').length>1)break;
            if(![...visited].some(other=>other===n||n.contains(other)||other.contains(n)))visited.add(n);
            break;
        }
    }
    if(!visited.size){
        const t=clean(root);
        if(!t||t.length<5||title.test(t))return 'loading';
        return 'fallback';
    }
    let shown=0;
    const items=[...visited];
    for(const row of items){
        row.setAttribute('data-qga-row','');
        if(matches(clean(row),tab))shown++;
        else row.setAttribute('data-qga-hide','');
    }
    if(tab){
        const sections=[...headings];
        sections.forEach((h,i)=>{
            if(!items.some(n=>!n.hasAttribute('data-qga-hide')&&(h.compareDocumentPosition(n)&4)&&
               (!sections[i+1]||(n.compareDocumentPosition(sections[i+1])&4))))h.setAttribute('data-qga-hide','');
        });
    }
    return shown ? 'ready':'empty';
    """#
}


enum StoryLinks {
    static func share(_ url:URL,facebook:Bool)->URL? {
        guard let owner=ProfileStory(Route.creator),owner.contains(url),
              let safe=owner.canonicalStory(url.absoluteString) ?? (url.path==owner.url.path ? owner.url:nil)
        else{return nil}
        var c=URLComponents()
        c.scheme="https";c.host=facebook ? "www.facebook.com":"wa.me"
        c.path=facebook ? "/sharer/sharer.php":"/"
        c.queryItems=[URLQueryItem(name:facebook ? "u":"text",value:safe.absoluteString)]
        return c.url
    }
}

struct StoryViewerRow:Identifiable {
    let user:AccountHit
    var id:String{user.id}
    let liked:Bool
    let reply:String
    static func decode(_ data:[[String]],owner:String)->[Self]{
        var seen=Set<String>()
        return data.compactMap{entry in
            guard entry.count==4 else{return nil}
            let id=entry[0].lowercased()
            guard id != owner,PersonalSurface.account(id) != nil,seen.insert(id).inserted else{return nil}
            return Self(user:AccountHit(id:id,name:"",picture:URL(string:entry[1])),liked:entry[2]=="1",reply:String(entry[3].prefix(180)))
        }
    }
    // Read only the matching owner's visible viewer list. Never infer viewers from suggestions.
    static let readList = #"""
    if(location.origin!=='https://www.instagram.com'||location.pathname.replace(/\/+$/,'')!==expected)return null;
    const visible=n=>n.getClientRects().length>0 && getComputedStyle(n).visibility!=='hidden';
    const label=n=>(n.getAttribute('aria-label')||n.innerText||'').replace(/[\u200e\u200f\u2066-\u2069]/g,'').replace(/\s+/g,' ').trim();
    const heading=/^(?:who viewed this story|viewers|seen by|viewed by|צופים|מי צפה בסטורי הזה|נצפה על ידי|נצפה על-ידי|צפו בסטורי)(?:\s*[:(]?\s*[\d,]+\)?(?: people| accounts| אנשים| חשבונות)?)?$|^[\d,]+\s+(?:viewers|צופים|צפו בסטורי|צפו)$/i;
    const title=n=>visible(n)&&heading.test(label(n))&&!n.closest('button,[role=button],a[href]');
    const buttons=[...document.querySelectorAll('button,[role=button]')];
    const trigger=buttons.find(n=>visible(n)&&heading.test(label(n))&&!n.closest('a'));
    const containers=[...document.querySelectorAll('[role=dialog],[aria-modal=true],[role=list],section')].reverse();
    const dialog=containers.find(d=>visible(d)&&[...d.querySelectorAll('h1,h2,h3,[role=heading],span')].some(title)&&d.querySelector('a[href] img,li img,[role=listitem] img'));
    const countFrom=n=>{
        const raw=n&&label(n);
        if(!raw||!heading.test(raw))return null;
        const value=raw.match(/\d[\d,]*/);
        if(!value||!/^(?:\d+|\d{1,3}(?:,\d{3})+)$/.test(value[0]))return null;
        return Number(value[0].replace(/,/g,''));
    };
    let seen=countFrom(trigger);
    if(!dialog){
        if(mayOpen&&trigger){trigger.click();return {opened:true,seen}}
        return seen==null?null:{seen};
    }
    let group='',rows=[];
    for(const a of dialog.querySelectorAll('h1,h2,h3,[role=heading],span,a[href]')){
        if(!visible(a))continue;
        if(a.tagName!=='A'){
            let s=label(a);
            if(title(a)){group='views';seen=countFrom(a)??seen}
            else if(/^(story replies|תגובות לסטורי)$/i.test(s))group='replies';
            else if(a.matches('h1,h2,h3,[role=heading]')||/^(suggested|suggestions|הצעות)/i.test(s))group='';
            continue;
        }
        if(!group||a.origin!==location.origin||a.closest('nav,header,footer'))continue;
        const m=a.pathname.match(/^\/([a-zA-Z0-9._]{1,30})\/?$/);
        if(!m)continue;
        let r=a.closest('li,[role=listitem]')||a.parentElement;
        for(let depth=0;r&&r!==dialog&&!r.querySelector('img')&&depth<3;depth++)r=r.parentElement;
        if(!r||r===dialog||!dialog.contains(r))continue;
        const img=r?.querySelector('img');
        if(!img||[...r.querySelectorAll('a[href]')].some(x=>x.pathname!==a.pathname))continue;
        const like=[...r.querySelectorAll('[aria-label]')].some(x=>/^(liked your story|liked this story|אהב את הסטורי שלך|אהבה את הסטורי שלך)$/i.test(label(x)));
        const reply=group==='replies'?r.querySelector('[dir=auto]:not(a *)')?.innerText||'':'';
        rows.push([m[1],img.currentSrc||img.src,like?'1':'',reply.trim()===m[1]?'':reply]);
    }
    return {seen,rows};
    """#
}

// Store only hashed slide identities. Viewing one item cannot mark the whole tray as seen.
struct StoryHistory {
    private(set) var expires:[String:Double]
    init(saved:[String:Double],now:Date=Date()){
        expires=saved.filter{$0.value>now.timeIntervalSince1970 && $0.value<=now.timeIntervalSince1970+86400}
    }
    private func key(_ owner:String,_ id:String)->String{
        Data(SHA256.hash(data:Data((owner.lowercased()+"|"+id).utf8))).base64EncodedString()
    }
    mutating func record(_ owner:String,_ id:String,until:Date){
        expires[key(owner,id)]=until.timeIntervalSince1970
    }
    func complete(_ owner:String,_ ids:[String],now:Date=Date())->Bool {
        !ids.isEmpty && ids.allSatisfy{(expires[key(owner,$0)] ?? 0)>now.timeIntervalSince1970}
    }
}
