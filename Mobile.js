// Simulate a 390 pt phone with Instagram's tab row inside the safe area.
location.pathname='/';
location.href='https://www.instagram.com/';
window.innerWidth=390; window.innerHeight=763;
let frame, signedOut=false, lastURL=null, inDialog=false;
window.requestAnimationFrame=cb=>{frame=cb};
function runFrame(){const cb=frame;frame=null;cb()}
const getComputedStyle=()=>({position:'fixed'});
function mock(link, label, nav=true) {
  const n=node(link,label,nav), original=n.getAttribute;
  const attrs=new Map();
  n.setAttribute=(k,v)=>{attrs.set(k,v);n.toggleAttribute(k,true)};
  n.removeAttribute=k=>{attrs.delete(k);n.toggleAttribute(k,false)};
  n.getAttribute=k=>attrs.has(k)?attrs.get(k):original(k);
  n.matches=()=>true; n.isConnected=true;
  n.closest=q=>q.includes('article')?(inDialog?n:null):n;
  return n;
}
const h=mock('/','Home'), r=mock('/reels/','Reels'), d=mock('/direct/inbox/','Messages'),
      s=mock('/explore/','Search'), a=mock('/someone/','Profile');
const bar=mock(null,'');
bar.children=[a,s,r,d,h];
bar.getBoundingClientRect=()=>({width:390,height:48,top:715});
for (const child of bar.children)child.parentElement=bar;
document.body={}; bar.parentElement=document.body;
document.querySelectorAll=q=>q.includes('a[href="/"]')?[h]:[];
const loginButton = mock('/accounts/login/','Log in');
document.querySelector=q=>signedOut && !q.startsWith('form')?loginButton:null;
root.setAttribute=k=>root.toggleAttribute(k,true);
root.removeAttribute=k=>root.toggleAttribute(k,false);
location.replace=url=>lastURL=url;
