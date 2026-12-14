function assertNative(ok,name){if(!ok)throw Error(name)}
runFrame();
assertNative(sent.length>0 && sent[0][0]==='home' && sent[0].length===6,'native home state '+JSON.stringify(sent)+' attrs '+bar.hasAttribute('data-quiet-dock')+' '+location.pathname);
assertNative(bar.hasAttribute('data-quiet-native'),'hide web controls only on acknowledgment');
assertNative(window.quietTarget('inbox').join(',')==='/direct/inbox,/someone,/,/direct/inbox,/explore','tab paths');
assertNative(window.quietSelect('home') && scrolled,'scroll to top');
assertNative(window.quietSelect('inbox') && opened,'original action');
assertNative(!window.quietSelect('skip'),'Reels cannot be selected');
location.pathname='/direct/t/567/';events['quiet-location']();runFrame();
assertNative(!bar.hasAttribute('data-quiet-native') && sent.at(-1).length===0,'no overlays in DM');
location.pathname='/';allowBar=false;events['quiet-location']();runFrame();
assertNative(!bar.hasAttribute('data-quiet-native'),'fallback on rejection');
allowBar=true;events['quiet-location']();runFrame();
assertNative(bar.hasAttribute('data-quiet-native'),'retry');
root.toggleAttribute('data-qg-lock',true);events['quiet-location']();runFrame();
assertNative(!bar.hasAttribute('data-quiet-native') && sent.at(-1).length===0,'no native controls on a reel');
root.toggleAttribute('data-qg-lock',false);
// A real three-control header, plus a horizontal tray. No cached personal media.
function topControl(path,label,left,width){
  const el=mock(path,label);
  el.contains=node=>node===el;
  el.style={getPropertyValue:k=>el[k]||'',setProperty:(k,v)=>el[k]=v};
  el.getBoundingClientRect=()=>({width,left,height:36,top:3});
  return el;
}
const brandTest=topControl('/','Instagram',12,100);
const plusTest=topControl('/create/','Create',284,40);
const heartTest=topControl('/accounts/activity/','Notifications',336,40);
const headerTest={getBoundingClientRect:()=>({width:390,left:0,right:390,height:48,top:0}),
  querySelector:()=>null,querySelectorAll:()=>[brandTest,plusTest,heartTest],isConnected:true};
const logoTest={parentElement:headerTest,closest:q=>q.includes('article')?null:brandTest};
const trayTest=mock(null,'Stories');
trayTest.closest=()=>null;
trayTest.getBoundingClientRect=()=>({width:390,height:100,top:49});
trayTest.querySelectorAll=()=>[{},{}];
const oldQueryAll=document.querySelectorAll;
document.querySelector=q=>q.includes('header svg')?logoTest:null;
document.querySelectorAll=q=>q.startsWith('ul,')?[trayTest]:oldQueryAll(q);
window.innerWidth=391;
events.pageshow();runFrame();
assertNative(brandTest['--qg-offset']==='133px' && plusTest['--qg-offset']==='-267px','center wordmark and align creation');
assertNative(heartTest['--qg-offset']==='-3px' && trayTest.hasAttribute('data-qg-stories'),'activity and tray');
const makeHeaderNode=(left,w)=> {
  const n=topControl(null,'',left,w);
  n.closest=t=>t.includes('article')?null:n;
  n.style.removeProperty=k=>delete n[k];
  return n;
};
const logoNode=makeHeaderNode(271,103), addNode=makeHeaderNode(60,24), heartNode=makeHeaderNode(16,24);
const liveHeader=makeHeaderNode(0,390);
liveHeader.closest=()=>null;
liveHeader.contains=()=>true;
liveHeader.getBoundingClientRect=()=>({width:390,left:0,right:390,top:0,height:44});
let icons=[logoNode,addNode,heartNode];
liveHeader.querySelectorAll=q=>q==='svg'?icons:icons.filter(n=>n.hasAttribute('data-qg-top'));
headerTest.isConnected=false;
const prevAll=document.querySelectorAll;
document.querySelectorAll=q=>q.startsWith('header,nav,')?[liveHeader]:prevAll(q);
window.innerWidth=390;events.pageshow();runFrame();
assertNative(addNode['--qg-offset']==='-35px' && logoNode['--qg-offset']==='-127.5px' && heartNode['--qg-offset']==='325px','Hebrew 390pt layout');
icons[2]=makeHeaderNode(16,24);
events['quiet-location']();runFrame();
assertNative(icons[2]['--qg-offset']==='325px' && addNode['--qg-offset']==='-35px','remounted control');

for(const [target,kind] of [[addNode,'create'],[icons[2],'activity']]){
  let stopped=false, prevented=false;
  const tap={target,isTrusted:true,preventDefault(){prevented=true},stopImmediatePropagation(){stopped=true}};
  const initial=sent.length;
  events.click(tap);
  assertNative(stopped&&prevented&&sent.length===initial+1&&sent.at(-1)[0]==='home-action'&&sent.at(-1)[1]===kind,'remounted '+kind+' should open only one native screen');
  events.click({...tap,isTrusted:false});
  assertNative(sent.length===initial+1,'ignore synthetic '+kind);
}

// Re-announce an identical dock when an inactive web view lost its acknowledgment.
events.play();
const beforeRepair=sent.length;
assertNative(window.quietRestoreHome(),'repair permitted on masked home');
runFrame();
assertNative(sent.length===beforeRepair+1 && sent.at(-1)[0]==='home','identical home dock restored');
location.pathname='/explore/';
assertNative(!window.quietRestoreHome(),'no home repair on search');
location.pathname='/';
const previousSelector=document.querySelector;
document.querySelector=q=>q.includes('dialog[open]')?{}:previousSelector(q);
assertNative(!window.quietRestoreHome(),'never cover modal');
document.querySelector=previousSelector;
