// Run before the normal feed tests, using a fresh mock verification page.
location.href='https://www.instagram.com/auth_platform/verify/';
location.pathname='/auth_platform/verify/';
const originalPush=history.pushState;
const platform = { isUserVerifyingPlatformAuthenticatorAvailable:async()=>true, isConditionalMediationAvailable:async()=>true };
window.PublicKeyCredential=platform;
let authWatch;
const DefaultObserver=MutationObserver;
MutationObserver=class {
  constructor(cb){authWatch=cb}
  observe(){}
  disconnect(){authWatch=null}
};
