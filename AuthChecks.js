if (events.click || events.touchmove || history.pushState!==originalPush || tab.hasAttribute('data-qg-hidden')) throw Error('guard active on verification');
for (const test of [platform.isUserVerifyingPlatformAuthenticatorAvailable,platform.isConditionalMediationAvailable]){
  test().then(value=>{ if (value!==false) throw Error('incorrect passkey support') });
}
location.pathname='/accounts/login/two_factor/';
authWatch();
if(events.click)throw Error('guard active on two-factor page');
MutationObserver=DefaultObserver;
location.pathname='/direct/t/8/';
location.href='https://www.instagram.com/direct/t/8/';
authWatch();
if (!events.click || authWatch || !tab.hasAttribute('data-qg-hidden')) throw Error('guard missing after login');
