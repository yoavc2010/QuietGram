import Foundation

enum LiveAudience:String,CaseIterable,Codable {
    case everyone="Everyone", friends="Close Friends", personal="Private"
    var symbol:String { switch self {case .everyone:return "person.2";case .friends:return "star.fill";case .personal:return "eye.slash"} }
}
enum LiveLink:String,CaseIterable,Codable {
    case web="Link", whatsapp="WhatsApp link", off="No link"
    var symbol:String {switch self {case .web:return "link";case .whatsapp:return "phone.circle";case .off:return "xmark.circle"}}
    var hint:String {switch self {case .web:return "Add a URL";case .whatsapp:return "Add a WhatsApp number";case .off:return ""}}
    func normalize(_ raw:String)->String? {
        let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        switch self {
        case .off:return ""
        case .whatsapp:
            let digits=text.filter{!" ()-".contains($0)}
            let n=digits.hasPrefix("+") ? String(digits.dropFirst()):digits
            guard (7...15).contains(n.count),n.first != "0",n.utf8.allSatisfy({(48...57).contains($0)}) else{return nil}
            return "https://wa.me/"+n
        case .web:
            guard !text.isEmpty,!text.contains(where:{$0.isWhitespace}),!text.hasPrefix("/") else{return nil}
            let input=text.contains("://") ? text:"https://"+text
            guard let url=URLComponents(string:input),["https","http"].contains(url.scheme?.lowercased() ?? ""),
                  url.user==nil,url.password==nil,let host=url.host,host.contains("."),
                  !host.contains(".."),!host.hasPrefix("."),!host.hasSuffix(".") else{return nil}
            return url.url?.absoluteString
        }
    }
}
struct LiveDraft:Codable,Equatable {
    var title=""
    var audience=LiveAudience.everyone
    var people=[String]()
    var link:LiveLink?
    var value=""
    var linkURL:String? {guard link != .off else{return nil};return link?.normalize(value)}
    var allowsProducer:Bool {audience == .everyone}
}
struct LivePlan:Identifiable,Codable {
    var id=UUID()
    var draft:LiveDraft
    var start:Date
    func isValid(now:Date)->Bool {
        !draft.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && start>now
    }
}
