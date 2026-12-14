import Foundation

@main struct LiveChecks{
    static func main()throws{
        var draft=LiveDraft()
        precondition(draft.allowsProducer && draft.linkURL==nil)
        for audience in [LiveAudience.friends,.personal]{
            draft.audience=audience
            precondition(!draft.allowsProducer)
        }
        draft.link = .web
        draft.value=" example.com/path?a=1 "
        precondition(draft.linkURL=="https://example.com/path?a=1")
        for value in ["javascript:alert(1)","/path","https://user:pwd@example.com","file:///tmp/local.mp4","example..com","https://", "broken text"]{
            precondition(LiveLink.web.normalize(value)==nil)
        }
        draft.link = .whatsapp
        draft.value="+1 (202) 555-0100"
        precondition(draft.linkURL=="https://wa.me/12025550100")
        precondition(LiveLink.whatsapp.normalize("050-1234")==nil)
        precondition(LiveLink.whatsapp.normalize("+123-abc-45678")==nil)
        draft.link = .off
        precondition(draft.linkURL==nil)
        let now=Date()
        var plan=LivePlan(draft:draft,start:now.addingTimeInterval(90))
        precondition(!plan.isValid(now:now))
        plan.draft.title="Set"
        precondition(plan.isValid(now:now))
        precondition(!plan.isValid(now:plan.start))
        let data=try JSONEncoder().encode([plan])
        let decoded=try JSONDecoder().decode([LivePlan].self,from:data)
        precondition(decoded.first?.draft==plan.draft && decoded.first?.start==plan.start)
        print("Live audience guard, links, plan validation and round trip passed")
    }
}
