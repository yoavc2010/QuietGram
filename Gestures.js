function check(ok,name) {if(!ok)throw Error(name)}
function stopped(name,target=item,extra={}) {
  let result=false;
  events[name]({target,preventDefault(){result=true},stopImmediatePropagation(){},...extra});
  return result;
}
check(tab.hasAttribute("data-qg-hidden") && profileTab.hasAttribute("data-qg-hidden"),'tabs hidden');
check(!item.hasAttribute('data-qg-hidden') && !messages.hasAttribute('data-qg-hidden'),'single items and inbox visible');
check(stopped('click',tab) && !stopped('click',item),'tap');
check(!stopped('touchmove'),'feed scroll');
history.pushState(null,'','/reels/');
check(location.href.endsWith('/direct/t/8/'),'no reels feed');
for(const path of ['/reel/a/', '/reels/a/', '/username/reel/a/']) {
  history.pushState(null,'',path);
  check(root.hasAttribute('data-qg-lock'),'lock '+path);
  check(stopped('touchmove') && stopped('wheel') && stopped('keydown',item,{key:'ArrowDown'}),'gesture block');
  check(stopped('click',node('/reel/b/')) && stopped('click',node(null,'Next reel')),'next button');
  check(!stopped('click',messages),'inbox access');
  check(!stopped('touchmove',item,{touches:[1,2]}),'zoom');
  history.replaceState(null,'','/reel/b/');
  check(location.href.endsWith(path),'prevent second reel');
  history.pushState(null,'','/direct/t/8/');
  check(!root.hasAttribute('data-qg-lock') && !stopped('touchmove'),'back to chat');
}
history.pushState(null,'','/reel/b/');
check(location.href.endsWith('/reel/b/'),'opening a different deliberate link after going back');
const mine=node('/quietgram_example/reels/','Reels',true);
check(!stopped('click',mine),'allow owner grid');
check(stopped('click',profileTab),'keep all other grids closed');
history.pushState(null,'','/quietgram_example/reels/');
check(!root.hasAttribute("data-qg-lock"),'own grid scrolls');
history.pushState(null,'','/quietgram_example/reel/first/');
check(root.hasAttribute("data-qg-lock")&&stopped('wheel')&&stopped('click',node('/reel/second/')),'no continuous play from own grid');
history.pushState(null,'','/direct/t/8/');
