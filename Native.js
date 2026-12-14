// Model WebKit's reply without networking. Only recognized controls surrender their taps.
const sent = [];
let allowBar=true;
window.webkit={messageHandlers:{quietDock:{postMessage(data){
  sent.push(data);
  return {catch(){},then(cb){cb(allowBar && data.length>0);return {catch(){}}}};
}}}};
window.scrollTo=()=>{scrolled=true};
window.matchMedia=()=>({matches:false});
let scrolled=false, opened=false;
d.click=()=>{opened=true};

const filterAttributes=new Map();
const readRoot=root.getAttribute;
root.setAttribute=(k,v)=>{root.toggleAttribute(k,true);filterAttributes.set(k,v)};
root.getAttribute=k=>filterAttributes.get(k)??readRoot(k);
root.removeAttribute=k=>{root.toggleAttribute(k,false);filterAttributes.delete(k)};
const addGuardListener=document.addEventListener; document.addEventListener=(event,callback,...args)=>{if(event==="play")events.play=callback;else addGuardListener(event,callback,...args)};
