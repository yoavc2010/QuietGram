const events = {};
const window = {addEventListener(n,cb){events[n]=cb}};
const location = {protocol:"https:",hostname:"www.instagram.com",href:"https://www.instagram.com/direct/t/8/",replace(path){this.href = new URL(path,this.href).href}};
function URL(path,base){Object.assign(this,resolveURL(path,base))}
const history = {pushState(a,b,path){location.replace(path)},replaceState(a,b,path){location.replace(path)}};
function node(href, label, nav=false) {
  const marked = new Set();
  return {nodeType:1,href,matches:()=>false,querySelector:()=>null,querySelectorAll:()=>[],
    getAttribute(n){return n==="href"?href:n==="aria-label"?label:null},
    closest(n){if(n.includes("textarea"))return null;if(n.startsWith("nav"))return nav?this:null;return this},
    hasAttribute(n){return marked.has(n)},toggleAttribute(n,b){if(b) marked.add(n);else marked.delete(n)}};
}
const tab = node('/reels/','Reels',true), profileTab = node('/username/reels/', 'רילס',true);
const item = node('/reel/a/','Reels'), messages = node('/direct/inbox/','Messages');
const root = node();
root.querySelectorAll=()=>[tab,profileTab,item,messages];
root.appendChild=e=>e.isConnected=true;
const document={documentElement:root,createElement:()=>({}),addEventListener(){}};
class MutationObserver {observe(){}}
