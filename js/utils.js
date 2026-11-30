"use strict";
/* ---------- utils ---------- */
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const normName=s=>String(s||'').trim().replace(/\s+/g,' ');
const normMobile=s=>{let m=String(s||'').replace(/\s+/g,'');if(m.startsWith('+91'))m=m.slice(3);return /^[6-9]\d{9}$/.test(m)?m:null};
const fmt=d=>d?d.toLocaleString('en-IN',{timeZone:'Asia/Kolkata',dateStyle:'medium',timeStyle:'short'})+' IST':'Coming Soon';
const toInp=d=>d?new Date(d.getTime()+19800000).toISOString().slice(0,16):'';
const fromInp=s=>s?new Date(Date.parse(s+':00Z')-19800000):null;
function getRegistrationAvailability(s,now){
  if(!s.registrationEnabled)return'closed';
  if(s.registrationOpensAt&&now<s.registrationOpensAt)return'not_open_yet';
  if(s.registrationDeadline&&now>s.registrationDeadline)return'closed';
  return'open';
}
/* ---------- types (documented) ----------
Registration{registrationId,fullName,department,customDepartment?,year,mobile,email,selectedActivities[],treasureHuntTeam?{teamName,members[{fullName,mobile,isLeader}]},createdAt:Date,status}
EventSettings{eventName,tagline,eventDate:Date|null,venue,description,contactDetails,registrationEnabled,registrationOpensAt:Date|null,registrationDeadline:Date|null} */
const DEPTS=['Chemistry','Computer Science','Mathematics','Zoology','Physics','Commerce','English','Data Science','Social Science & Economics'];
const UG_YEARS=['1st Year','2nd Year','3rd Year'];
const PG_YEARS=['PG 1st Year','PG 2nd Year'];
const YEARS=[...UG_YEARS,...PG_YEARS];
const yearsForDepartment=department=>department==='Computer Science'?[...UG_YEARS,...PG_YEARS]:department==='Data Science'?['1st Year']:UG_YEARS;
const IC={
 game:'<path d="M12 2l9 5v10l-9 5-9-5V7z"/><path d="M12 22V12M3 7l9 5 9-5"/>',
 hunt:'<rect x="3" y="3" width="7" height="7" rx="1"/><rect x="14" y="3" width="7" height="7" rx="1"/><rect x="3" y="14" width="7" height="7" rx="1"/><path d="M14 14h3v3h-3zM21 14v3M17 21h4"/>',
 react:'<path d="M13 2L4 14h7l-1 8 9-12h-7z"/>'};
const ic=(k,c='w-6 h-6')=>`<svg class="${c}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${IC[k]}</svg>`;
const ACT={
 game:{n:'3D GAME CHALLENGE',d:'A custom 3D endless-runner challenge inspired by popular endless-runner games.',t:'Individual',c:'text-blue-600 bg-blue-50'},
 hunt:{n:'TREASURE HUNT',d:'A team-based campus QR-code treasure hunt where participants solve clues and progress through stages.',t:'Team of 2',c:'text-violet-600 bg-violet-50'},
 react:{n:'WORD DEDUCTION GAME',d:'A Wordle-style word puzzle: guess the hidden five-letter computer-related word in six attempts using colour clues.',t:'Individual',c:'text-cyan-600 bg-cyan-50'}};
