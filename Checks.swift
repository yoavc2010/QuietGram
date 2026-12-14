import JavaScriptCore
import Foundation
@main struct Checks {
    static func main() throws {
        do{
            let now=Date(timeIntervalSince1970:1000000)
            var log=StoryHistory(saved:[:],now:now)
            precondition(!log.complete("test",[],now:now))
            log.record("test","123",until:now.addingTimeInterval(100))
            precondition(!log.complete("test",["123","124"],now:now))
            log.record("test","124",until:now.addingTimeInterval(100))
            precondition(log.complete("test",["123","124"],now:now))
            precondition(!log.complete("other",["123","124"],now:now))
            precondition(!log.complete("test",["123","124","125"],now:now))
            precondition(!StoryHistory(saved:log.expires,now:now.addingTimeInterval(101)).complete("test",["124"],now:now.addingTimeInterval(101)))
            let more=(0..<64).map{AccountHit(id:"music\($0)",name:"מוזיקה",picture:nil)}
            precondition(AccountLookup.combined(more,more,term:"מוזיקה").count==64)
            precondition(SearchHistory.unique(more).count==30)
            let context=JSContext()!
            context.evaluateScript("""
            var location={origin:'https://www.instagram.com',pathname:'/stories/person/123/'},innerWidth=390,innerHeight=800;
            var n=0,video={tagName:'VIDEO',readyState:4,getBoundingClientRect:()=>({left:0,right:390,top:0,width:390,height:700})},
            bar=v=>({getAttribute:()=>v,getBoundingClientRect:()=>({width:120,top:10,bottom:12,height:2})});
            var document={hidden:false,querySelectorAll:q=>q.startsWith('video')?[video]:[bar(100),bar(n)]}
            """)
            let atEnd="(function(owner){"+ProfileStory.atEnd+"})('person')"
            precondition(context.evaluateScript(atEnd)?.toBool()==false)
            context.evaluateScript("n=42")
            precondition(context.evaluateScript(atEnd)?.toBool()==true)
            context.evaluateScript("location.pathname='/stories/other/456/'")
            precondition(context.evaluateScript(atEnd)?.toBool()==false)
            print("Story completion, expiry, new slides, account isolation and expanded account search OK")
        }

        let activityJS=JSContext()!
        activityJS.evaluateScript(ActivityFilter.rules)
        let acceptsNotice=activityJS.objectForKeyedSubscript("matches")!
        for (msg,mode) in [("hello",0),("name\nFollowing",1),("name commented: 🔥",2),("התחיל לעקוב אחריך",3),("tagged you",4),("liked your reel",5),("reached 100",6)]{
            precondition(acceptsNotice.call(withArguments:[msg,mode])!.toBool())
        }
        precondition(!acceptsNotice.call(withArguments:["name started following you",1])!.toBool())
        activityJS.evaluateScript("(function(tab){"+ActivityFilter.style+"})")
        precondition(activityJS.exception==nil)
        precondition(ActivityRoute.accepts(ActivityRoute(path:"/accounts/activity",account:"my.name").url))
        precondition(!ActivityRoute.accepts(URL(string:"https://www.instagram.com/reels/")))
        func route(_ location:String) -> Route { Route(URL(string: location, relativeTo: Route.home)!.absoluteURL) }
        for path in ["/reels","/reels/?hl=en","/reel/","/user/reels/", "/reels/audio/abc/", "/reels/trending/"] {
            precondition(route(path) == .feed && !Route.page.permits(route(path)))
        }
        for path in ["/direct/t/23/","/p/x/","/user/","/share/reel/abc/","/"] { precondition(route(path) == .page) }
        for path in ["https://instagram.com.example.org/reel/x","http://instagram.com/","https://example.org/","instagram://reels"] {
            precondition(!Route.page.permits(route(path)))
        }
        precondition(Route(Route.myReels) == .page && Route.isCreator(Route.myReels))
        for path in ["/quietgram_example.extra/reels/", "/another/reels/", "/reels/","/quietgram_example/reels/explore/"]{precondition(route(path) == .feed)}
        precondition(!FeedChrome.compact(offset:-16,wasCompact:false))
        precondition(FeedChrome.compact(offset:52,wasCompact:false))
        precondition(FeedChrome.compact(offset:30,wasCompact:true))
        precondition(!FeedChrome.compact(offset:30,wasCompact:false))
        precondition(!FeedChrome.compact(offset:0,wasCompact:true))
        precondition(390-2*FeedChrome.sideInset(width:390,compact:false)==345)
        precondition(390-2*FeedChrome.sideInset(width:390,compact:true)==290)
        precondition(FeedChrome.videoHeight(width:390,viewport:844)==620)
        for width:CGFloat in [320,375,390,393,430]{
            let bar=width-2*FeedChrome.sideInset(width:width,compact:true)
            precondition((bar-16)/5>=44)
        }
        print("Feed scroll, dock geometry and touch sizes OK")
        let link=ReelRef(url:URL(string:"https://www.instagram.com/reel/Short_82-/?igsh=AAA"))
        precondition(link?.code=="Short_82-" && ReelRef(url:link?.url)==link)
        for location in ["https://www.instagram.com/reels/audio/","https://www.instagram.com/other/reel/Short_82-/","https://www.instagram.com/reel/Short_82-/other/","https://evil.example/p/Short_82-/","http://www.instagram.com/reel/Short_82-/"]{
            precondition(ReelRef(url:URL(string:location))==nil)
        }
        let reportJS=JSContext()!
        reportJS.evaluateScript(ReelReader.parse)
        let fields=reportJS.objectForKeyedSubscript("extract")!.call(withArguments:["Views\nViews\n1,200\nFollowers\n23%\nNon-followers\n77%\nInteractions\n70\nFollowers\n50%\nComments\n0\nSaves\n3\nFacebook\nViews\n100\nComments\n4"])!.toDictionary() as! [String:String]
        precondition(fields==["views":"1,200","followers":"23%","others":"77%","interactions":"70","comments":"0","saves":"3","facebook":"100"])
        let trialReport=reportJS.objectForKeyedSubscript("extract")!.call(withArguments:["Summary\nTrial reel\nViews\n125\nViewers\n12\nAverage watch time\n1s\nFollows\n0\nSkip rate\n8.2%\nLower\nShare rate\n0.0%\nLike rate\n1.5%\nSave rate\n0.0%"])!.toDictionary() as! [String:String]
        precondition(trialReport==["views":"125","viewers":"12","average":"1s","follows":"0","skipRate":"8.2%","likeRate":"1.5%","saveRate":"0.0%","shareRate":"0.0%"])
        print("Trial report labels, views and zero rates OK")
        reportJS.evaluateScript("(function(){"+ReelReader.read+"})")
        precondition(reportJS.exception==nil)
        let reel = Route.reel("a_B")
        precondition(reel.permits(route("/direct/t/45/")))
        precondition(!reel.permits(route("/reel/b/")))
        precondition(reel.permits(route("/name/reel/a_B/?igsh=x")))
        precondition(route("/reels/a_B/") == reel)
        for path in ["/auth_platform/verify/", "/challenge/", "/accounts/login/two_factor/", "https://accountscenter.instagram.com/auth/"] {
            precondition(Route.isSignIn(URL(string: path, relativeTo: Route.home)?.absoluteURL))
        }
        for path in ["/", "/direct/inbox/", "/reel/a/", "https://accountscenter.instagram.com.example.org/auth/", "http://accounts.instagram.com/"] {
            precondition(!Route.isSignIn(URL(string: path, relativeTo: Route.home)?.absoluteURL))
        }
        let config = ["home","","home","profile","inbox","search"]
        precondition(DockState(config, url: Route.home)?.items == [.home,.inbox,.search,.profile])
        precondition(DockState(config + ["home"], url: Route.home) == nil)
        for path in ["/accounts/login/", "/direct/t/1/", "/stories/name/", "/reel/a/", "/reels/"] {
            precondition(DockState(config, url:URL(string:path, relativeTo:Route.home)?.absoluteURL) == nil)
        }
        for path in ["/reels/","//example.org", "/direct/t/4/","/login", "/../", "/%2F", "/accounts/"] {
            precondition(DockItem.profile.destination(path) == nil)
        }
        precondition(DockItem.inbox.destination("/direct/inbox") != nil)
        precondition(DockItem.home.destination("/") != nil)
        precondition(DockItem.profile.destination("/sample.test/") != nil)
        let photo=DockState(config+["jpeg:YWJj"],url:Route.home)
        precondition(photo?.selecting(.inbox).selected == .inbox && photo?.thumbnail == Data("abc".utf8))
        precondition(DockState(config+["jpeg:"+String(repeating:"a",count:25000)],url:Route.home)==nil)
        let exit=SearchExit.destination
        precondition(exit(Route.home,.home,true) == .home)
        precondition(exit(Route.home,.home,false)==nil)
        precondition(exit(DockItem.profile.destination("/sample.test/"),.profile,true) == .profile)
        precondition(exit(DockItem.inbox.destination("/direct/inbox/"),.inbox,true) == .inbox)
        for route in ["/accounts/login/","/explore/","/search/","/reels/","/direct/t/12/","https://other.example/"] {
            precondition(exit(URL(string:route,relativeTo:Route.home)?.absoluteURL,.profile,true)==nil)
        }
        precondition(exit(nil,.home,true)==nil)
        precondition(FeedChrome.headerHeight==176 && FeedChrome.controlsHeight==56)
        for bubbleBottom in [75.0,88.0,104.0,120.0] {
            precondition(bubbleBottom <= FeedChrome.headerHeight)
        }
        print("Search return eligibility and activity popover bounds OK")
        print("Swift routing and native tab selection OK")
        for path in ["/", "/stories/create/"] {
            precondition(StoryGate.permitted(URL(string:path,relativeTo:Route.home)?.absoluteURL))
        }
        for path in ["/stories/person/123", "/p/123/", "/direct/t/234/", "/accounts/login/", "/reels/", "https://example.com/", "https://accountscenter.instagram.com/"] {
            precondition(!StoryGate.permitted(URL(string:path,relativeTo:Route.home)?.absoluteURL))
        }
        precondition(ProfessionalRoute.insights(30).query=="timeframe=30")
        for day in [7,14,30,60,90] {precondition(ProfessionalRoute.insights(day).query=="timeframe=\(day)" && ProfessionalRoute.allows(ProfessionalRoute.insights(day)))}
        precondition(ProfessionalRoute.business(ProfessionalRoute.suite))
        precondition(!ProfessionalRoute.business(ProfessionalRoute.insights(30)))
        for path in ["https://www.instagram.com/reel/test/","https://www.instagram.com/reels/", "https://business.facebook.com.example.org/latest/home", "instagram://camera","https://www.facebook.com/watch/", "https://www.instagram.com/"] {
            precondition(!ProfessionalRoute.allows(URL(string:path)!))
        }
        print("Insights and Meta navigation checks OK")
        precondition(StoryDestination.valid("example.org/a?q=3")?.absoluteString=="https://example.org/a?q=3")
        for input in ["javascript:alert(1)","http://example.org","https://a@b.example","instagram://reels","not a url"] {
            precondition(StoryDestination.valid(input)==nil)
        }
        let profile=DashboardSeries.owner("/tester/")!
        precondition(DashboardSeries.owner("/TESTER")==profile && DashboardSeries.owner("/accounts/")==nil)
        precondition(DashboardSeries.fraction("52,3%")==0.523 && DashboardSeries.fraction("101%")==nil)
        precondition(DashboardSeries.count("151,614")==151614 && DashboardSeries.count("3.7K")==nil)
        let now=Date()
        let yesterday=Calendar.current.date(byAdding:.day,value:-1,to:now)!
        let old=Calendar.current.date(byAdding:.day,value:-90,to:now)!
        var snapshots=DashboardSeries.updated([],["views":"1"],now:old)
        snapshots=DashboardSeries.updated(snapshots,["views":"12,003"],now:yesterday)
        snapshots=DashboardSeries.updated(snapshots,["views":"12,305","interactions":"92"],now:now)
        snapshots=DashboardSeries.updated(snapshots,["views":"12,306"],now:now)
        precondition(snapshots.count==2 && snapshots.first?.counts["views"]==12003 && snapshots.last?.counts["views"]==12306 && snapshots.last?.counts["interactions"]==92)
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:folder)}
        let cache=try DashboardSeries.save(owner:profile,period:30,report:["views":"50"],directory:folder)
        let repeated=try DashboardSeries.save(owner:profile,period:30,report:["views":"52"],directory:folder)
        let alternate=try DashboardSeries.save(owner:profile,period:7,report:["interactions":"8"],directory:folder)
        let separate=try DashboardSeries.save(owner:DashboardSeries.owner("/another/")!,period:30,report:["visits":"2"],directory:folder)
        precondition(cache.count==1 && repeated.count==1 && repeated[0].counts["views"]==52 && alternate[0].counts["views"]==nil && separate[0].counts["views"]==nil)
        print("Chart percentages, retention, refresh, period and profile isolation OK")
        precondition(PersonalSurface(Route.home) == .home && PersonalSurface(URL(string:"https://www.instagram.com/explore/")) == .search)
        precondition(PersonalSurface(Route.inbox)==nil && PersonalSurface(Route.login)==nil)
        precondition(PersonalSurface.account("@Example.dj")?.lastPathComponent=="example.dj")
        for other in ["/another/p/xyz123/","/p/xyz123/","/mine/reels/","/mine/../p/id123/","https://example.org/mine/p/xyz123/"] {
            precondition(PersonalSurface.post(other,owner:"mine")==nil)
        }
        precondition(PersonalSurface.post("/mine/p/xyz123/",owner:"mine") != nil)
        precondition(PersonalSurface.account("../reels")==nil && PersonalSurface.account("explore")==nil)
        precondition(PersonalSurface.media("https://img.cdninstagram.com/p.jpg") != nil && PersonalSurface.media("https://a.cdninstagram.com.fake.org/p.jpg")==nil)
        print("Personal post ownership, navigation and search validation OK")
        func layout(_ path:String)->LoadLayout? {LoadLayout(URL(string:path,relativeTo:Route.home)?.absoluteURL)}
        precondition(layout("/") == .home && layout("/profile.name/") == .profile && layout("/direct/inbox/") == .inbox)
        precondition(layout("/direct/t/123/") == .chat && layout("/reel/code/") == .reel && layout("/p/code/") == .post)
        for path in ["/explore/","/search/","/accounts/login/","/challenge/","/stories/create/","/reels/"]{precondition(layout(path)==nil)}
        print("Loading states and sign-in exclusions OK")
        let disk=SearchHistory(profile:"/test.one/",folder:folder)!
        let otherDisk=SearchHistory(profile:"/test.two/",folder:folder)!
        let hit=AccountHit(id:"Artist",name:"Artist",picture:nil)
        let item=AccountHit(id:"DJ.example",name:"DJ",picture:nil)
        let myStory=ProfileStory(Route.creator)!
        let exact=myStory.url.appendingPathComponent("9823",isDirectory:true)
        precondition(myStory.canonicalStory(exact.absoluteString+"?tracking=ignored#frag")==exact)
        precondition(myStory.canonicalStory(myStory.url.absoluteString)==nil)
        precondition(myStory.canonicalStory("https://instagram.com/stories/"+Route.creator+"/9823/")==exact)
        precondition(myStory.canonicalStory("https://m.instagram.com/stories/"+Route.creator+"/9823/")==exact)
        precondition(myStory.canonicalStory("https://accounts.instagram.com/stories/"+Route.creator+"/9823/")==nil)
        precondition(myStory.canonicalStory("https://www.instagram.com/stories/another/9823/")==nil)
        precondition(StoryLinks.share(URL(string:"https://s.cdninstagram.com/clip")!,facebook:false)==nil)
        for fb in [false,true]{
            let share=StoryLinks.share(exact,facebook:fb)!
            precondition(share.host==(fb ? "www.facebook.com":"wa.me"))
            precondition(URLComponents(url:share,resolvingAgainstBaseURL:false)?.queryItems?.first?.value==exact.absoluteString)
        }
        let audience=StoryViewerRow.decode([["artist","https://outside.example/q","1","hello"],["ARTIST","","",""],[Route.creator,"","",""],["/reel","","",""],["bad"]],owner:Route.creator)
        precondition(audience.count==1 && audience[0].id=="artist" && audience[0].liked && audience[0].reply=="hello" && audience[0].user.picture==nil)
        let probe=JSContext()!
        let probeScript="(function(expected,mayOpen){"+StoryViewerRow.readList+"})('/stories/test/123',true)"
        _=probe.evaluateScript("var location={origin:'https://www.instagram.com',pathname:'/stories/test/456/'};")
        precondition(probe.evaluateScript(probeScript)?.isNull==true && probe.exception==nil)
        _=probe.evaluateScript("location.pathname='/stories/test/123/';var clicks=0;var getComputedStyle=n=>({visibility:'visible'});var button={getClientRects:()=>[1],innerText:'Delete story',getAttribute:()=>'',closest:()=>null,click:()=>clicks++};var document={querySelectorAll:q=>q.startsWith('button')?[button]:[]};")
        precondition(probe.evaluateScript(probeScript)?.isNull==true && probe.evaluateScript("clicks")?.toInt32()==0)
        _=probe.evaluateScript("button.innerText='Seen by 23'")
        precondition(probe.evaluateScript(probeScript)?.objectForKeyedSubscript("seen")?.toInt32()==23 && probe.evaluateScript("clicks")?.toInt32()==1)
        _=probe.evaluateScript("button.innerText='נצפה על ידי 1,234 אנשים'")
        precondition(probe.evaluateScript(probeScript)?.objectForKeyedSubscript("seen")?.toInt32()==1234)
        _=probe.evaluateScript("button.innerText='Seen by 1.2K'")
        precondition(probe.evaluateScript(probeScript)?.isNull==true && probe.evaluateScript("clicks")?.toInt32()==2)
        _=probe.evaluateScript("""
        button.innerText='Seen by 18 people';
        var headingNode={...button,tagName:'SPAN',innerText:'Viewers'};
        var avatar={currentSrc:'https://s.cdninstagram.com/avatar'};
        var link={...button,tagName:'A',origin:location.origin,pathname:'/actual_user/'};
        var row={querySelector:q=>avatar,querySelectorAll:q=>q==='a[href]'?[link]:[]};
        link.parentElement=row;
        var modal={...button,querySelector:q=>avatar,querySelectorAll:q=>[headingNode,link],contains:r=>r===row};
        document.querySelectorAll=q=>q.startsWith('button')?[button]:[modal];
        """)
        let modalRows=probe.evaluateScript(probeScript)?.objectForKeyedSubscript("rows")?.toArray() as? [[String]]
        precondition(modalRows?.first?.first=="actual_user" && probe.evaluateScript("clicks")?.toInt32()==2)
        print("Story activity, sharing and viewer boundaries OK")
        let selected=ProfileStory("Example.dj")!
        precondition(selected.url.absoluteString=="https://www.instagram.com/stories/example.dj/")
        precondition(selected.contains(selected.url) && selected.contains(selected.url.appendingPathComponent("12345")))
        for wrong in ["/stories/another/","/stories/highlights/123","/example.dj/","/stories/example.dj/text","https://other.org/stories/example.dj/"]{
            precondition(!selected.contains(URL(string:wrong,relativeTo:Route.home)!.absoluteURL))
        }
        for invalid in ["highlights","create","../other","reels","accounts","/test/"]{precondition(ProfileStory(invalid)==nil)}
        precondition(ProfileStory.homeTarget(path:"/Example.dj/",displayed:"")==selected)
        precondition(ProfileStory.homeTarget(path:"/example.dj",displayed:"Example.dj")==selected)
        precondition(ProfileStory.homeTarget(path:"/another/",displayed:"example.dj")==nil)
        for route in ["","/","/highlights/","/stories/example.dj/","/explore","//other.org","/example.dj/reels/"] {
            precondition(ProfileStory.homeTarget(path:route,displayed:"")==nil)
        }
        print("Home story works without tray markup and rejects account changes")
        let stories=JSContext()!
        stories.evaluateScript(#"""
        const location={origin:'https://www.instagram.com',pathname:'/example.dj/'};
        let disabled=false,highlight=false,edit=false,ring=true,clickable=true,link=null,offset=0;
        const canvas={getBoundingClientRect:()=>({width:165,height:165,top:2.5,left:2.5+offset})};
        const button={getAttribute:k=>k==='aria-disabled'?String(disabled):'',querySelectorAll:()=>ring?[canvas]:[]};
        const portrait={get alt(){return edit?'Change profile photo':"example.dj's profile picture"},
          getBoundingClientRect:()=>({width:150,height:150,top:10,left:10}),
          closest(q){if(q.includes('highlights'))return highlight?{}:null;if(q.includes('/stories/'))return link;return clickable?button:null}};
        const document={querySelector:()=>({querySelectorAll:()=>[portrait]})};
        """#)
        func indicator(_ setup:String="")->String? {
            stories.evaluateScript(setup)
            return stories.evaluateScript("(function(owner){"+ProfileStory.inspect+"})('example.dj')")?.toString()
        }
        precondition(indicator()=="active")
        precondition(indicator("highlight=true")=="wait")
        precondition(indicator("highlight=false;edit=true")=="plain")
        precondition(indicator("edit=false;disabled=true")=="plain")
        precondition(indicator("disabled=false;offset=80")=="plain")
        precondition(indicator("offset=0;ring=false;clickable=false")=="plain")
        precondition(indicator("link={origin:location.origin,pathname:'/stories/example.dj/'}")=="active")
        stories.evaluateScript("document.querySelector=()=>({querySelectorAll:()=>[{tagName:'LI',innerText:'8.1M followers'}]})")
        let readCount="(function(owner){"+ProfileStory.followers+"})('example.dj')"
        precondition(stories.evaluateScript(readCount)?.toString()=="8.1M followers")
        stories.evaluateScript("document.querySelector=()=>({querySelectorAll:()=>[{tagName:'LI',innerText:'120 following'}]})")
        precondition(stories.evaluateScript(readCount)?.toString()=="")
        precondition(indicator("location.pathname='/another/'")=="wait")
        print("Search stories: live ring, highlights, photo editor, wrong profiles and routing OK")
        precondition(DockItem.search.targetScript=="window.quietTarget?.('search')")
        precondition(DockItem.home.targetScript=="window.quietTarget?.('home')")
        let legacy=try JSONDecoder().decode(AccountHit.self,from:Data(#"{"id":"original","name":"Test"}"#.utf8))
        precondition(legacy.verified==nil)
        precondition(AccountLookup.subtitle("ESPN · 28.9 מיליון עוקבים",followers:"28.9M followers")=="ESPN · 28.9M followers")
        precondition(AccountLookup.subtitle("DJ · 2026",followers:"12.3K followers")=="DJ · 2026 · 12.3K followers")
        precondition(AccountLookup.subtitle("שם 🎤 · 19 אלף עוקבים",followers:"")=="שם 🎤 · 19K followers")
        precondition(AccountLookup.subtitle("DJ 🎧",followers:"")=="DJ 🎧")
        let singer=AccountHit(id:"song.dj",name:"שם דומה",picture:nil)
        let partial=AccountHit(id:"song.dj.live",name:"artist",picture:nil)
        var memo=SearchMemo()
        memo.insert([singer],for:"song",now:10)
        precondition(memo.hits(for:"song",now:54)==[singer] && memo.hits(for:"song",now:55)==nil)
        precondition(memo.hits(for:"son",now:11)==nil && SearchMemo().hits(for:"song",now:11)==nil)
        for i in 0..<16 {memo.insert([singer],for:String(i),now:12)}
        precondition(memo.hits(for:"song",now:13)==nil)
        let then=ProcessInfo.processInfo.systemUptime
        for _ in 0..<1000 {precondition(memo.hits(for:"0",now:13)==[singer])}
        print("Search cache isolation, expiry and eviction OK, 1000 local hits in ms:",(ProcessInfo.processInfo.systemUptime-then)*1000)
        precondition(AccountLookup.term(" @SonG.Dj ")=="song.dj")
        precondition(AccountLookup.combined([partial,singer],[singer],term:"song.dj")==[singer,partial])
        precondition(AccountLookup.combined([singer,partial],[hit],term:"שם דו")==[singer])
        precondition(AccountLookup.combined([], [hit],term:"arti")==[hit])
        precondition(AccountLookup.combined([partial],[],term:"other").isEmpty)
        let lookup=JSContext()!
        lookup.evaluateScript(#"""
        const location={origin:'https://www.instagram.com',pathname:'/explore/'};
        class InputEvent {constructor(name){this.type=name}}
        class Event extends InputEvent {}
        class HTMLInputElement {get value(){return this.q||''} set value(x){this.q=x}}
        let opened=false,typed=false;
        const field=Object.assign(new HTMLInputElement(),{
          type:'text',placeholder:'חפש/י',getAttribute:()=>'',closest:()=>null,hasAttribute:()=>opened,
          setAttribute:()=>{},focus(){document.activeElement=this},click(){opened=true},
          dispatchEvent(e){if(e.type==='input')typed=true},getBoundingClientRect:()=>({width:460})
        });
        const link={pathname:'/song.dj/',origin:location.origin,innerText:'song.dj\nשם דומה',
          closest:()=>null,querySelector:()=>null,querySelectorAll:()=>[],getBoundingClientRect:()=>({width:520,height:60})};
        const document={body:{querySelectorAll:()=>typed?[link,{...link,pathname:'/reel/1234/'}]:[]},querySelectorAll:q=>q==='input'?[field]:[]};
        """#)
        func stage(_ term:String)->JSValue {
            let f=lookup.evaluateScript("(function(term){"+AccountLookup.script+"})")!
            return f.call(withArguments:[term])!
        }
        precondition(stage("song").forProperty("state")?.toString()=="opening")
        precondition(stage("song").forProperty("state")?.toString()=="typing")
        precondition(stage("song").forProperty("rows")?.toArray()?.count==1)
        precondition(stage("song").forProperty("rows")?.atIndex(0)?.atIndex(3)?.toString()=="0")
        lookup.evaluateScript(#"link.innerText='song.dj\nDJ 👨‍👩‍👧‍👦 🎚️'"#)
        precondition(stage("song").forProperty("rows")?.atIndex(0)?.atIndex(1)?.toString()=="DJ 👨‍👩‍👧‍👦 🎚️")
        lookup.evaluateScript("link.querySelector=q=>q.startsWith('svg')?{}:null")
        precondition(stage("song").forProperty("rows")?.atIndex(0)?.atIndex(3)?.toString()=="1")
        precondition(stage("new").forProperty("state")?.toString()=="typing")
        lookup.evaluateScript("location.pathname='/accounts/login/'")
        precondition(stage("safe").forProperty("state")?.toString()=="waiting")
        print("Account search, input activation, partial and Hebrew matches, account-only results OK")
        try disk.save([hit,item,hit,AccountHit(id:"reels",name:"",picture:nil)])
        let restored=SearchHistory(profile:"/TEST.ONE/",folder:folder)!
        precondition(restored.load()==[hit,item] && otherDisk.load()==nil)
        try restored.save([item])
        precondition(disk.load()==[item])
        try restored.save([])
        precondition(disk.load()==[] && SearchHistory(profile:"/explore/",folder:folder)==nil)
        let searches=[SearchVisit(text:" My Song ",account:item),.account(hit),SearchVisit(text:"my song",account:nil),SearchVisit(text:"מוזיקה",account:nil)]
        try disk.saveVisits(searches)
        let reloaded=disk.loadVisits()!
        precondition(reloaded.count==3 && reloaded.first?.text=="my song" && reloaded.first?.account==item && reloaded.last?.account==nil)
        precondition(disk.load()==[item,hit] && otherDisk.loadVisits()==nil)
        try disk.saveVisits([])
        precondition(disk.loadVisits()==[])
        precondition(SearchSection.allCases.map(\.rawValue)==["Profiles","Audio","Tags"])
        precondition(SearchSection.tags.term("  #DJ Music  ")=="#djmusic")
        let track=["/reels/audio/123456/","Night","DJ Music · 25 reels","https://bad.example/cover.jpg"]
        let audio=SearchResource(track,section:.audio,term:"dj music")
        precondition(audio?.title=="Night" && audio?.image==nil && audio?.url?.absoluteString=="https://www.instagram.com/reels/audio/123456/")
        precondition(SearchResource(track,section:.audio,term:"unknown")==nil)
        precondition(SearchResource(track,section:.tags,term:"night")==nil)
        for path in ["/reel/abcd/","/p/123456/","https://bad.example/reels/audio/123/","/reels/audio/abc/","/explore/tags/%2F/"]{
            for section in SearchSection.allCases{
                precondition(SearchResource([path,"DJ","DJ",""],section:section,term:"dj")==nil)
            }
        }
        let tagHebrew=SearchResource(["/explore/tags/מוזיקה/","#מוזיקה","10 posts",""],section:.tags,term:"#מוזי")
        precondition(tagHebrew?.title=="#מוזיקה" && tagHebrew?.subtitle=="10 posts")
        let searchProbe=JSContext()!
        searchProbe.evaluateScript(#"""
        const location={origin:'https://www.instagram.com',pathname:'/explore/'};
        const visible=()=>({width:120,height:52});
        const field={value:'dj',type:'search',getBoundingClientRect:visible,closest:()=>null};
        const row={origin:location.origin,closest:()=>null,querySelector:()=>null,innerText:'DJ\nMusic',getBoundingClientRect:visible};
        const links=['/reel/abcd/','/reels/audio/321/','/explore/tags/dj/','/p/hello/'].map(pathname=>({...row,pathname}));
        const document={querySelectorAll:q=>q==='input'?[field]:q==='a[href]'?links:[]};
        """#)
        let collect=searchProbe.evaluateScript("(function(term,audio){"+SearchResource.script+"})")!
        func count(_ term:String,_ audio:Bool)->Int{collect.call(withArguments:[term,audio])!.toArray()!.count}
        precondition(count("dj",true)==1 && count("dj",false)==1 && count("other",true)==0)
        let spider="ספיידרמן"
        let termURL=SearchSection.keywordURL(spider)!
        precondition(URLComponents(url:termURL,resolvingAgainstBaseURL:false)?.queryItems?.first?.value==spider)
        precondition(SearchResource(["/reels/audio/88/","סְפַּיְידֶר־מֶן","שיר",""],section:.audio,term:spider) != nil)
        precondition(SearchResource(["","ספיידר מן","אודיו מקורי",""],section:.audio,term:spider)?.url==nil)
        precondition(SearchResource(["/explore/tags/ספיידר_מן/","#ספיידר_מן","",""],section:.tags,term:spider) != nil)
        precondition(SearchResource.tag(" #ספיידר מן ")==spider && SearchResource.tag("x/../y")==nil)
        var pool=[AccountHit]()
        for i in 0..<9{
            let page=(i*4..<(i*4+5)).map{AccountHit(id:"user\($0)",name:"ספיידר מן",picture:nil)}
            pool=AccountLookup.profiles(pool+page,[],term:spider)
            precondition(pool.count==min(30,i*4+5))
        }
        precondition(pool.count==30 && Set(pool.map(\.id)).count==30 && pool.last?.id=="user29")
        searchProbe.evaluateScript(#"""
        field.value="ספיידרמן";
        const audioTab={textContent:'אודיו',getBoundingClientRect:visible,getAttribute:()=> 'true'};
        const audioRow={...row,innerText:'ספיידר מן\nפסקול'};
        const tagRow={...row,innerText:'#ספיידרמן\n100 פוסטים'};
        document.querySelectorAll=q=>q==='input'?[field]:q.startsWith('[role="tab"]')?[audioTab]:q.startsWith('[role="option"]')?[audioRow]:[];
        """#)
        precondition(count(spider,true)==1 && count(spider,false)==0)
        searchProbe.evaluateScript(#"""
        audioTab.textContent='תגיות';field.value='#ספיידרמן';
        document.querySelectorAll=q=>q==='input'?[field]:q.startsWith('[role="tab"]')?[audioTab]:q.startsWith('[role="option"]')?[tagRow]:[];
        """#)
        precondition(count("#"+spider,false)==1 && count("#"+spider,true)==0)
        print("Hebrew Spider-Man audio, tag buttons, separators and 5-to-30 profile paging passed")
        searchProbe.evaluateScript("location.pathname='/accounts/login/'")
        precondition(count("dj",true)==0 && count("dj",false)==0)
        print("Search categories, account history, Hebrew tags, audio links and video exclusion OK")
        print("Recent search retention, isolation, duplicate and deletion checks OK")
        let reference=Date(timeIntervalSince1970:1797159204)
        var ig=DailyReport(owner:Route.creator,asset:"12",business:"34",daily:[:])
        ig.merge(["2026-12-10":["views":4],"2026-12-12":["views":0,"net":5],"2026-12-13":["views":100]],now:reference)
        var comparison=ig
        precondition(comparison.change("views",days:7,now:reference)==nil)
        for offset in 0..<14 {
            let d=DailyReport.pacific.date(byAdding:.day,value:-offset,to:DailyReport.end(reference))!
            comparison.daily[DailyReport.dateKey(d)]=["views":offset<7 ? 3:2,"reach":1]
        }
        precondition(comparison.change("views",days:7,now:reference)==50)
        precondition(comparison.sum("views",days:7,now:reference)==21)
        precondition(comparison.sum("reach",days:7,now:reference)==nil)
        precondition(comparison.sum("views",days:30,now:reference)==nil)
        for offset in 14..<30 {
            let date=DailyReport.pacific.date(byAdding:.day,value:-offset,to:DailyReport.end(reference))!
            comparison.daily[DailyReport.dateKey(date)]=["views":1]
        }
        precondition(comparison.sum("views",days:30,now:reference)==51)
        precondition(comparison.change("reach",days:7,now:reference)==nil)
        do {
            let next=DailyReport.interval(30,now:reference).until
            let overnight=DailyReport.pacific.date(byAdding:.day,value:1,to:next)!
            precondition(DailyReport.end(overnight)==next)
            precondition(comparison.sum("views",days:30,now:overnight)==nil)
            let fresh=DailyReport.dateKey(next)
            let plan=comparison.requests(days:30,now:overnight)
            precondition(plan.first?.day==fresh && plan.count<=7 && Set(plan.map{$0.day}).count==plan.count)
            comparison.merge([fresh:["views":8,"interactions":2]],now:overnight)
            precondition(comparison.sum("views",days:30,now:overnight)==58)
            precondition(comparison.sum("reach",days:30,now:overnight)==nil)
            let all=DailyReport.resolve(saved:[:],sums:["views":"51","clicks":"10"],web:["views":"69","reach":"3"],verified:true,period:["views":"72"])
            precondition(all==["views":"72","clicks":"10","reach":"3"])
            precondition(DailyReport.resolve(saved:[:],sums:["views":"51"],web:["views":"69"],verified:true,period:[:])["views"]==nil)
            let dst=ISO8601DateFormatter().date(from:"2026-03-09T09:00:00Z")!
            let range=DailyReport.interval(1,now:dst)
            precondition(range.until.timeIntervalSince(range.start)==23*3600)
            print("Dashboard rollover, missing day, source priority and DST OK")
        }
        let check=TrendWindow(metric:"views",days:7,daily:ig.samples(now:reference),now:DailyReport.local(DailyReport.end(reference)))
        precondition(check.samples.count==2 && check.isolated.count==2 && check.samples.last?.counts==["views":0])
        precondition(check.drawable && check.card(metric:"views",total:nil)?.value=="—")
        precondition(check.card(metric:"views",total:"15")?.value=="15")
        let reach=TrendWindow(metric:"reach",days:7,daily:check.samples.map{DashboardSample(day:$0.day,counts:["reach":5])},now:DailyReport.local(DailyReport.end(reference)))
        precondition(reach.card(metric:"reach",total:nil)?.value=="5")
        precondition(!TrendWindow(metric:"views",days:7,daily:[],now:reference).drawable)
        precondition(ig.url.absoluteString.contains("time_range=%257B"))
        print("Daily dates, gaps, and measured zero OK")
        precondition(DashboardSeries.readings(["net":"−7","views":"1.5K"])==["net":-7])

        let creatorTest=#"{"owner":"quietgram_example","updated":1736000000,"items":[{"code":"abc_QGG","trial":true,"posted":1730000000,"caption":"test"},{"code":"abc-123","trial":false,"posted":1735990000,"caption":"test"}]}"#
        let library=try CreatorIndex.verified(Data(creatorTest.utf8))
        precondition(library.items.count==2 && library.items.filter(\.trial).count==1 && library.publications(days:30).count==30)
        precondition(library.publications(days:30).compactMap{$0.counts["published"]}.reduce(0,+)==1)
        precondition(Route(library.items[0].url) == .reel("abc_QGG"))
        let picture=PersonalSurface.post("/mine/p/xyz123/",owner:"mine")!
        let video=PersonalSurface.post("/mine/reel/xyz123/",owner:"mine")!
        let trial=library.items.first{$0.trial}!
        precondition(trial.views==nil)
        let statuses=creatorTest.replacingOccurrences(of:"\"trial\":false",with:"\"trial\":false,\"sharedToFeed\":false")
        let privateList=try CreatorIndex.verified(Data(statuses.utf8))
        precondition(privateList.items.allSatisfy{$0.inTrials && !$0.inHome})
        let hidden=privateList.items.last!
        precondition(!PersonalSurface.isVideo(hidden.url,known:hidden))
        precondition(CreatorIndex.order(publicCodes:["pinned","older"],saved:["first","older"],first:"first")==["first","pinned","older"])
        precondition(CreatorIndex.order(publicCodes:["new"],saved:["old"],first:"trial")==["new","old"])
        print("Trial exclusion and stable feed opening OK")
        let withViews=creatorTest.replacingOccurrences(of:"\"trial\":true",with:"\"trial\":true,\"views\":0")
        let zero=try CreatorIndex.verified(Data(withViews.utf8))
        precondition(zero.items.first{$0.trial}?.views==0)
        let observed=creatorTest.replacingOccurrences(of:"\"trial\":false",with:"\"trial\":false,\"observedTrial\":1736000000,\"snapshot\":{\"average\":\"1s\"}")
        let played=try CreatorIndex.verified(Data(observed.utf8))
        precondition(played.items.last?.knownTrial==true && played.items.last?.inTrials==true)
        let shared=observed.replacingOccurrences(of:"\"trial\":false",with:"\"trial\":false,\"sharedToFeed\":true")
        let graduated=try CreatorIndex.verified(Data(shared.utf8))
        precondition(graduated.items.last?.inTrials==false)
        let invalidSnapshot=observed.replacingOccurrences(of:"1s",with:"fake")
        precondition((try? CreatorIndex.verified(Data(invalidSnapshot.utf8)))==nil)
        let negative=withViews.replacingOccurrences(of:"\"views\":0",with:"\"views\":-1")
        precondition((try? CreatorIndex.verified(Data(negative.utf8)))==nil)
        let known=library.items.first{!$0.trial}!
        precondition(!PersonalSurface.isVideo(picture,known:nil) && PersonalSurface.isVideo(video,known:nil))
        precondition(!PersonalSurface.isVideo(picture,known:known) && !PersonalSurface.isVideo(trial.url,known:trial))
        precondition(PersonalSurface.isVideo(PersonalSurface.post("/mine/p/"+known.code+"/",owner:"mine")!,known:known))
        print("Only verified personal reels in feed OK")
        for bad in [creatorTest.replacingOccurrences(of:"abc_QGG",with:"../../reels"),creatorTest.replacingOccurrences(of:"quietgram_example",with:"someone")] {
            precondition((try? CreatorIndex.verified(Data(bad.utf8)))==nil)
        }
        if let path=ProcessInfo.processInfo.environment["QG_VALIDATE_INDEX"] {
            let report=try JSONDecoder().decode(DailyReport.self,from:Data(contentsOf:URL(fileURLWithPath:path)))
            let readings=report.samples(now:reference)
            precondition(readings.count<=90 && readings.allSatisfy{$0.day<=DailyReport.local(DailyReport.end(reference))})
            print("Verified daily bins",DailyReport.keys.map{k in readings.filter{$0.counts[k] != nil}.count})
            let media=try CreatorIndex.verified(Data(contentsOf:URL(fileURLWithPath:path)))
            precondition(media.firstHome?.code==media.items.filter{$0.inHome && $0.cover != nil}.sorted{$0.date>$1.date}.first?.code)
            precondition(media.firstHome?.inTrials != true)
            print("Items, trials, daily bins",media.items.count,media.items.filter(\.trial).count,media.publications(days:30).count)
        }
        let meta=JSContext()!
        meta.evaluateScript(#"""
        var location={origin:"https://business.facebook.com",pathname:"/latest/insights/results",search:""};
        class URLSearchParams {get(k){return k==="asset_id"?"12":"34"}}
        const rows=[["","1796976000","1797062400"],["Primary","87","0"]].map(values=>({cells:values.map(textContent=>({textContent}))}));
        const table={rows,querySelector:()=>({textContent:'צפיות'}),querySelectorAll:()=>[table]};
        var account="\u200bאינסטגרם";
        var document={querySelectorAll:s=>s==="table"?[table]:[{textContent:account}]};
        """#)
        func result(_ id:String)->DailyReport.Rows? {
            meta.evaluateScript("(function(asset,business){"+DailyReport.script+"})('"+id+"','34')")?.toDictionary() as? DailyReport.Rows
        }
        precondition(result("12")==["2026-12-11":["views":87],"2026-12-12":["views":0]])
        precondition(result("45")==[:])
        meta.evaluateScript("rows[0].cells[1].textContent='1796976000000'; rows[1].cells[1].textContent='1,234';rows[1].cells[2].textContent='—'")
        precondition(result("12")==["2026-12-11":["views":1234]])
        meta.evaluateScript("account='Facebook'")
        precondition(result("12")==[:])
        print("Daily report reader, Hebrew UI, Instagram and asset isolation OK")
        let js=JSContext()!
        js.evaluateScript("var location={protocol:'https:',hostname:'www.instagram.com',pathname:'/accounts/insights/'};var document={querySelector:()=>null,body:{}}")
        func evaluate(_ rows:String)->[String:String] {
            js.setObject(rows,forKeyedSubscript:"rows" as NSString)
            js.evaluateScript("document.body.innerText=rows")
            return js.evaluateScript(InsightsReader.script)?.forProperty("data")?.toDictionary() as? [String:String] ?? [:]
        }
        let fixed=ISO8601DateFormatter().date(from:"2026-12-14T12:00:00Z")!
        func matches(_ header:String,_ now:Date=fixed,_ days:Int=30)->Bool {
            _=evaluate(header+"\nViews\n42")
            let span=js.evaluateScript(InsightsReader.script)?.forProperty("range")?.toArray() as? [String] ?? []
            return DailyReport.matches(span,days:days,now:now)
        }
        precondition(matches("Last 30 days\nNov 14 – Dec 13"))
        precondition(matches("30 הימים האחרונים\n14 בנוב׳ - 13 בדצמ׳"))
        precondition(matches("Last 30 days (Nov 14, 2026 - Dec 13, 2026)"))
        precondition(!matches("Last 30 days") && !matches("Nov 15 – Dec 14") && !matches("Nov 14, 2025 – Dec 13, 2025"))
        precondition(matches("Nov 15 – Dec 14",fixed.addingTimeInterval(86400)))
        precondition(matches("Dec 7–13",fixed,7))
        precondition(matches("Dec 15, 2026 – Jan 13, 2027",ISO8601DateFormatter().date(from:"2027-01-14T12:00:00Z")!))
        precondition(DailyReport.resolve(saved:["views":"1"],sums:["views":"2"],web:["views":"3"],verified:false,period:[:])["views"]==nil)
        precondition(DailyReport.resolve(saved:[:],sums:[:],web:["views":"3K"],verified:true,period:["views":"3004"])["views"]=="3004")
        print("Instagram exact dates EN/HE, stale windows, next day, year change and fallback OK")
        let english=evaluate("Last 30 days\nViews\n18,250\nFollowers\n40%\nNon-followers\n60%\nReels\n81%\nAccounts reached\n5,225\nInteractions\n340\nReels\n70%")
        precondition(english["reach"]=="5,225" && english["views"]=="18,250" && english["views_reels"]=="81%" && english["interactions_reels"]=="70%")
        let extra=evaluate("Last 14 days\nViewers\n680\nGender\nWomen\n40.1%\nMen\n59.9%\nMost active times\n12a\n3a\n6a\n9a\n12p\n3p\n6p\n9p\n45\n20\n60\n80\n85\n92\n84\n76")
        precondition(extra["viewers"]=="680" && extra["women"]=="40.1%" && extra["hour15"]=="92" && extra["hour0"]=="45")
        precondition(evaluate("Most active times\n18\n51\n25\n40\n38\n15\n44\n50")["hour0"]==nil)
        let grouped=evaluate("Views\n412\nViews\nFollowers\n12%\nNon-followers\n88%\nFollowers\nNon-followers\nReels\nStories\n76%\n24%\nInteractions\n221\nInteractions\nReels\nStories\nPosts\n63%\n21%\n16%\nProfile activity\nProfile visits\n41\nExternal link taps\n3\nFollowers\n512\nTotal followers")
        precondition(grouped["views_reels"]=="76%" && grouped["views_stories"]=="24%" && grouped["interactions_posts"]=="16%" && grouped["interactions_reels"]=="63%" && grouped["total"]=="512")
        precondition(evaluate("Views\n25\nReels\nStories\n90%")["views_stories"]==nil)
        let hebrew=evaluate("30 הימים האחרונים\nצפיות 7,100\nאינטראקציות\n284\nביקורים בפרופיל\n107\nלחיצות על קישורים חיצוניים\n0")
        precondition(hebrew["visits"]=="107" && hebrew["views"]=="7,100" && hebrew["taps"]=="0")
        precondition(evaluate("Followers\n90%\nViews\n—").isEmpty)
        js.evaluateScript("location.hostname='example.org'")
        precondition(evaluate("Views\n132").isEmpty)
        print("Insights and story link tests OK")
        let engine = JSContext()!
        engine.exceptionHandler = { _, exc in fatalError(exc?.toString() ?? "JS exception") }
        let parse: @convention(block) (String, String) -> [String:String] = { raw,base in
            let u = URL(string:raw, relativeTo:URL(string:base)!)!.absoluteURL
            return ["protocol":(u.scheme ?? "") + ":", "hostname":u.host ?? "", "pathname":u.path, "href":u.absoluteString]
        }
        engine.setObject(parse, forKeyedSubscript:"resolveURL" as NSString)
        func run(_ file:String) throws { engine.evaluateScript(try String(contentsOfFile:file,encoding:.utf8)) }
        try run("BrowserStub.js")
        try run("Auth.js")
        try run("Guard.js")
        try run("AuthChecks.js")
        print("Verification isolation and post-login guard OK")
        try run("Gestures.js")
        try run("Mobile.js")
        try run("Guard.js")
        try run("MobileChecks.js")
        engine.evaluateScript("signedOut=false; location.pathname='/';")
        try run("Native.js")
        try run("Guard.js")
        try run("NativeChecks.js")
        try run("StoryChecks.js")
        print("Story entry, video support and isolation OK")
        print("Native dock and fallback checks OK")
        print("Mobile navigation and sign-in checks OK")
        print("JavaScriptCore navigation, buttons, touch, wheel and keyboard checks OK")
    }
}
