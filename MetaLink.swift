import CryptoKit
import Foundation

// The iPhone never exports the receiving private key. A matching fingerprint
// is checked by the user on both screens before approving the Mac transfer.
enum MetaLink {
    static let receiver=Curve25519.KeyAgreement.PrivateKey()
    static var publicPart:Data{receiver.publicKey.rawRepresentation}
    static func fingerprint(_ bytes:Data)->String{
        SHA256.hash(data:bytes).prefix(5).map{String(format:"%02X",$0)}.joined()
    }
    static func key(_ secret:SharedSecret)->SymmetricKey{
        secret.hkdfDerivedSymmetricKey(using:SHA256.self,salt:Data("QuietGram-v39".utf8),sharedInfo:Data("Meta QR".utf8),outputByteCount:32)
    }
    static func open(_ bytes:Data,privateKey:Curve25519.KeyAgreement.PrivateKey=receiver)throws->Data{
        guard bytes.count>60 else{throw ReelError("Invalid pairing QR.")}
        let sender=try Curve25519.KeyAgreement.PublicKey(rawRepresentation:bytes.prefix(32))
        let secret=try privateKey.sharedSecretFromKeyAgreement(with:sender)
        return try AES.GCM.open(try AES.GCM.SealedBox(combined:bytes.dropFirst(32)),using:key(secret))
    }
    static func policy(owner:String,hasIdentity:Bool,skipped:Bool,expired:Bool)->Bool{
        owner==Route.creator && !skipped && (!hasIdentity || expired)
    }
}
extension MetaIdentity {
    static let onboarding="QuietGram.connect.deferred."+Route.creator
    static let renewal="QuietGram.connect.renew."+Route.creator
    static var needsRenewal:Bool{UserDefaults.standard.bool(forKey:renewal)}
    static func didConnect(){
        UserDefaults.standard.removeObject(forKey:renewal)
        UserDefaults.standard.removeObject(forKey:onboarding)
    }
    static func flagExpired(_ old:MetaIdentity) {
        guard old.token==read()?.token else{return}
        UserDefaults.standard.set(true,forKey:renewal)
    }
}

