// Simplified 390pt Instagram story tray. Do not confuse a friend's story,
// highlight or page header with the account's own add button.
const meCard=makeHeaderNode(283,98);
const addBadge=makeHeaderNode(299,12);
const portrait=makeHeaderNode(295,74);
meCard.getBoundingClientRect=()=>({left:283,top:53,width:98,height:108});
addBadge.getBoundingClientRect=()=>({left:299,top:115,width:12,height:12});
portrait.getBoundingClientRect=()=>({left:295,top:57,width:74,height:74});
meCard.querySelector=q=>q==='img'?portrait:null;
meCard.querySelectorAll=q=>q==='svg'?[addBadge]:[];
meCard.innerText='הסטורי שלך';
meCard.contains=el=>el===meCard || el===portrait || el===addBadge;
trayTest.contains=n=>n===meCard;
trayTest.querySelectorAll=()=>[meCard];
events.pageshow();runFrame();
assertNative(meCard.hasAttribute('data-quiet-add'),'own plus recognized');
const count=sent.length;
events.pointerdown({target:meCard,isTrusted:false});
events.pointerdown({target:d,isTrusted:true});
assertNative(sent.length===count,'ignore unrelated and synthetic taps');
events.pointerdown({target:portrait,isTrusted:true});
assertNative(sent.at(-1).join(',')==='story-picker,prepare','native picker armed');
events.click({target:{tagName:'INPUT',type:'file',accept:'image/jpeg,image/png'}});
assertNative(sent.at(-1).join(',')==='story-picker,image','honor photo-only upload');
events.pointerdown({target:addBadge,isTrusted:true});
events.click({target:{tagName:'INPUT',type:'file',accept:'image/*,video/*'}});
assertNative(sent.at(-1).join(',')==='story-picker,media','video permitted');
meCard.querySelectorAll=()=>[];
events.pageshow();runFrame();
assertNative(!meCard.hasAttribute('data-quiet-add'),'existing story still plays');
for(const [path,expected] of [['/','home'],['/explore/','search'],['/explore/search/','search'],['/direct/inbox/',null],['/someone/',null],['/accounts/login/',null],['/stories/create/',null],['/','home']]){
  location.pathname=path;
  events.play();
  assertNative(root.getAttribute('data-qg-clean')===expected,'clean surface '+path);
}
