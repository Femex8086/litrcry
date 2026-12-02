/* ---------- render ---------- */
let rid=0;
let filterTimer=null,participantLookupTimer=null;
let publicDataCache=null,publicDataPromise=null,publicDataFetchedAt=0;
async function getPublicData(force=false){
 if(!force&&publicDataCache&&Date.now()-publicDataFetchedAt<60000)return publicDataCache;
 if(publicDataPromise)return publicDataPromise;
 publicDataPromise=Promise.all([svc.getSettings(),svc.getActivities()])
  .then(([settings,activities])=>{publicDataCache={settings,activities};publicDataFetchedAt=Date.now();return publicDataCache})
  .finally(()=>{publicDataPromise=null});
 return publicDataPromise;
}
function backendErrorPanel(error){return`<div class="card p-8 text-center" role="alert"><h1 class="text-xl font-extrabold">Backend unavailable</h1><p class="mt-3 text-sm text-slate-600">${esc(apiErrorMessage(error,'The server could not load this page.'))}</p><button class="btn-s mt-5" data-do="retry">Try again</button></div>`}
async function draw(){const r=route(),my=++rid,app=$('#app');
 if(r==='admin-login'){app.innerHTML=adminLogin();return}
 if(r==='admin-forgot-password'){app.innerHTML=adminForgotPassword();return}
 if(r==='admin-setup'){app.innerHTML=adminSetup();return}
 if(r==='admin-reset-password'){app.innerHTML=adminResetPassword();return}
 try{
  if(r.startsWith('admin')){
   app.innerHTML=layout(r,sk());
   const authenticated=await svc.getAdminSession();if(my!==rid)return;
   if(!authenticated){go('admin-login');return}
   const jobs=[svc.getSettings(),svc.list(r==='admin-registrations'?{search:A.q,department:A.dept,year:A.year,activityCode:A.act}: {})];
   if(r==='admin')jobs.push(svc.getOverview());
   const result=await Promise.all(jobs);if(my!==rid)return;const[s,rs,summary]=result;A.regs=rs;
   app.innerHTML=layout(r,r==='admin'?overview(rs,summary):r==='admin-registrations'?regsPg():settingsPg(s));return;
  }
  const {settings:s,activities}=await getPublicData();if(my!==rid)return;
  app.innerHTML=r==='register'?register(s,activities):r==='success'?successPg(s):home(s,activities);
  if(scrollTo){const t=document.getElementById(scrollTo);scrollTo=null;t&&t.scrollIntoView()}
 }catch(error){if(my!==rid)return;
  const fallbackSettings={eventName:'DIGITAL IQ 2026',tagline:'Computer Literacy Day Programme',eventDate:new Date('2026-12-02T08:00:00Z'),venue:'Mary Matha Arts & Science College, Mananthavady, Kerala',description:'A computer-literacy event organized by the IT Club – Department of Computer Science. Explore digital challenges, test your skills and learn something new.',contactDetails:'',registrationEnabled:true,registrationOpensAt:null,registrationDeadline:new Date('2026-12-02T08:00:00Z')};
  const fallbackActivities=['game','hunt','react'].map(code=>({code,name:ACT[code].n}));
  if(r==='home')app.innerHTML=home(fallbackSettings,fallbackActivities);
  else if(r==='register')app.innerHTML=register(fallbackSettings,fallbackActivities);
  else app.innerHTML=r.startsWith('admin')?layout(r,backendErrorPanel(error)):backendErrorPanel(error)
 }
}
window.addEventListener('hashchange',()=>{const h=location.hash.slice(1);if(/(?:^|&)access_token=|(?:^|&)type=recovery|error_code=otp_expired/.test(h))return;navOpen=false;closeModal();if(!route().startsWith('admin-reg'))A.regs=null;window.scrollTo(0,0);draw()});
/* ---------- events ---------- */
document.addEventListener('click',async e=>{const b=e.target.closest('[data-do]');if(!b)return;const v=b.dataset.v;
 switch(b.dataset.do){
  case'scroll':navOpen=false;if(route()!=='home'){scrollTo=v;go('home')}else{navOpen=false;draw().then(()=>document.getElementById(v)?.scrollIntoView())}break;
  case'navtoggle':navOpen=!navOpen;draw();break;case'navclose':navOpen=false;break;
  case'retry':draw();break;
  case'connect-drive':{b.disabled=true;b.textContent='Connecting…';try{const url=await svc.connectGoogleDrive();window.location.assign(url)}catch(error){b.disabled=false;b.textContent='Connect Google Drive';toast(apiErrorMessage(error,'Could not start Google Drive connection. Try again.'),'err')}break;}
  case'tact':{const on=F.acts.includes(v);F.acts=on?F.acts.filter(x=>x!==v):[...F.acts,v];if(v==='hunt')F.members=on?[]:[{fullName:'',mobile:''}];draw();break}
  case'copy':try{await navigator.clipboard.writeText(v);toast('Registration ID copied')}catch{toast('Select the ID and copy it manually','err')}break;
  case'pw':pwShow=!pwShow;{const a=$('#l-e').value;draw().then(()=>{$('#l-e').value=a})}break;
  case'logout':try{await svc.logout();A.regs=null;go('admin-login')}catch(x){toast(apiErrorMessage(x,'Could not sign out. Try again.'),'err')}break;
  case'mclose':closeModal();break;case'mclose-bg':if(e.target===b)closeModal();break;
  case'view':modal(details(A.regs.find(r=>r.registrationId===v)));break;
  case'view-payment-screenshot':{b.disabled=true;b.textContent='Loading…';try{const blob=await svc.getPaymentScreenshot(v);if(!blob.type.startsWith('image/'))throw new Error('Invalid image');if(paymentPreviewUrl)URL.revokeObjectURL(paymentPreviewUrl);paymentPreviewUrl=URL.createObjectURL(blob);modal(`<div class="flex items-center justify-between gap-3"><h2 class="text-lg font-extrabold">Payment screenshot</h2><button type="button" class="btn-s !px-3" data-do="mclose" aria-label="Close payment screenshot">✕ Close</button></div><img src="${paymentPreviewUrl}" alt="Payment screenshot for ${esc(v)}" class="mt-4 mx-auto max-h-[70vh] w-auto max-w-full rounded-xl object-contain"/><div class="mt-4 flex justify-end"><button type="button" class="btn-p" data-do="mclose">Close</button></div>`)}catch(error){toast('No screenshot is available, or the secure file could not be opened.','err')}finally{b.disabled=false;b.textContent='View payment screenshot'}break;}
  case'edit':{const r=A.regs.find(x=>x.registrationId===v);EM={...r,selectedActivities:[...r.selectedActivities]};modal(editForm());break}
  case'del':{const r=A.regs.find(x=>x.registrationId===v);modal(`<h2 class="text-lg font-extrabold">Cancel registration?</h2><p class="mt-2 text-sm text-slate-600">Cancel ${esc(r.fullName)} (${r.registrationId})? This action cannot be undone.</p><div class="flex gap-2 mt-5"><button class="btn-d" data-do="delok" data-v="${v}">Cancel registration</button><button class="btn-s" data-do="mclose">Keep registration</button></div>`);break}
  case'delok':try{await svc.cancelRegistration(v);A.regs=A.regs.filter(r=>r.registrationId!==v);closeModal();$('#tbl').innerHTML=tbl();toast('Registration cancelled')}catch(x){toast(apiErrorMessage(x,'Could not cancel registration. Try again.'),'err')}break;
  case'csv':try{const csv=await svc.exportRegistrations({search:A.q,department:A.dept,year:A.year,activity_code:A.act});modal(`<h2 class="text-lg font-extrabold">Export CSV</h2><p class="text-sm text-slate-500 mt-1">CSV data was prepared by the secure server.</p><textarea id="csvt" class="inp mt-3 h-40 font-mono text-xs" readonly>${esc(csv)}</textarea><div class="flex gap-2 mt-4"><button class="btn-p" data-do="csvdl">Download file</button><button class="btn-s" data-do="csvcp">Copy text</button><button class="btn-s" data-do="mclose">Close</button></div>`)}catch(x){toast(apiErrorMessage(x,'Could not export registrations. Try again.'),'err')}break;
  case'treasure-csv':try{
   const huntRows=await svc.list({activityCode:'hunt'});
   const rows=huntRows.filter(r=>r.status==='registered'&&r.selectedActivities.includes('hunt')&&r.treasureHuntTeam&&Array.isArray(r.treasureHuntTeam.members)&&r.treasureHuntTeam.members.length===2);
   if(!rows.length){toast('No active Treasure Hunt team registrations to export.','err');break}
   const escCell=value=>{let v=String(value??'').replace(/\r?\n/g,' ').trim();if(/^[=+\-@]/.test(v))v="'"+v;return '"'+v.replace(/"/g,'""')+'"';};
   const header=['registration_id','team_name','participant_1_name','participant_1_mobile','participant_2_name','participant_2_mobile','department','year','email','registered_at','status'];
   const csv=[header,...rows.map(r=>{const members=r.treasureHuntTeam.members;return[r.registrationId,r.treasureHuntTeam.teamName,members[0].fullName,members[0].mobile,members[1].fullName,members[1].mobile,r.department,r.year,r.email,r.createdAt.toLocaleString('en-IN'),r.status]})].map(row=>row.map(escCell).join(',')).join('\\r\\n');
   modal(`<h2 class="text-lg font-extrabold">Treasure Hunt Registrations CSV</h2><p class="text-sm text-slate-500 mt-1">${rows.length} active two-member teams · Includes both participants' names and mobile numbers.</p><textarea id="treasureCsvText" class="inp mt-3 h-40 font-mono text-xs" readonly>${esc(csv)}</textarea><div class="flex flex-wrap gap-2 mt-4"><button class="btn-p" data-do="treasure-csvdl">Download CSV</button><button class="btn-s" data-do="treasure-csvcp">Copy CSV</button><button class="btn-s" data-do="mclose">Close</button></div>`);
  }catch(x){toast(apiErrorMessage(x,'Could not prepare Treasure Hunt CSV. Try again.'),'err')}break;
  case'treasure-csvdl':{const text=$('#treasureCsvText').value;const url=URL.createObjectURL(new Blob(['\uFEFF',text],{type:'text/csv;charset=utf-8'}));const a=document.createElement('a');a.href=url;a.download='digital-iq-2026-treasure-hunt-registrations.csv';a.click();URL.revokeObjectURL(url);break}
  case'treasure-csvcp':{const t=$('#treasureCsvText');t.select();try{await navigator.clipboard.writeText(t.value);toast('Treasure Hunt CSV copied')}catch{toast('Press Ctrl+C to copy the selected text','err')}break}
  case'portal-csv':try{
   const rows=await svc.list({});
   const escCell=value=>{let v=String(value??'').replace(/\r?\n/g,' ').trim();if(/^[=+\-@]/.test(v))v="'"+v;return '"'+v.replace(/"/g,'""')+'"';};
   const header=['registration_id','full_name','mobile','department','year'];
   const eligible=rows.filter(r=>r.status==='registered'&&r.registrationId&&r.fullName&&r.mobile);
   const csv=[header,...eligible.map(r=>[r.registrationId,r.fullName,r.mobile,r.department,r.year])].map(row=>row.map(escCell).join(',')).join('\r\n');
   if(!eligible.length){toast('No active registered students to export.','err');break}
   modal(`<h2 class="text-lg font-extrabold">Student Portal Import CSV</h2><p class="text-sm text-slate-500 mt-1">${eligible.length} active participant records · Ready for the Student Portal bulk import format.</p><p class="text-xs text-slate-500 mt-2">Columns: registration_id, full_name, mobile, department, year</p><textarea id="portalCsvText" class="inp mt-3 h-40 font-mono text-xs" readonly>${esc(csv)}</textarea><div class="flex flex-wrap gap-2 mt-4"><button class="btn-p" data-do="portal-csvdl">Download CSV</button><button class="btn-s" data-do="portal-csvcp">Copy CSV</button><button class="btn-s" data-do="mclose">Close</button></div>`);
  }catch(x){toast(apiErrorMessage(x,'Could not prepare Student Portal CSV. Try again.'),'err')}break;
  case'portal-csvdl':{const text=$('#portalCsvText').value;const url=URL.createObjectURL(new Blob([text],{type:'text/csv;charset=utf-8'}));const a=document.createElement('a');a.href=url;a.download='digital-iq-student-portal-import.csv';a.click();URL.revokeObjectURL(url);break}
  case'portal-csvcp':{const t=$('#portalCsvText');t.select();try{await navigator.clipboard.writeText(t.value);toast('Student Portal CSV copied')}catch{toast('Press Ctrl+C to copy the selected text','err')}break}
  case'csvdl':{const a=document.createElement('a');a.href=URL.createObjectURL(new Blob([$('#csvt').value],{type:'text/csv'}));a.download='digital-iq-2026-registrations.csv';a.click();break}
  case'csvcp':{const t=$('#csvt');t.select();try{await navigator.clipboard.writeText(t.value);toast('CSV copied')}catch{toast('Press Ctrl+C to copy the selected text','err')}break}}});
document.addEventListener('change',e=>{const t=e.target;if(t.matches('[data-payment-proof]')){const file=t.files?.[0]||null;if(file&&(file.size>5*1024*1024||!['image/jpeg','image/png','image/webp'].includes(file.type))){paymentScreenshot=null;t.value='';const selected=document.getElementById('payment-proof-selected');if(selected){selected.textContent='';selected.hidden=true}toast('Choose a JPG, PNG or WEBP image up to 5 MB.','err');return}paymentScreenshot=file;E.paymentScreenshot='';const selected=document.getElementById('payment-proof-selected');if(selected){selected.textContent=file?'Selected: '+file.name:'';selected.hidden=!file}const error=document.getElementById('payment-proof-error');if(error){error.textContent='';error.hidden=true}}});
document.addEventListener('input',e=>{const t=e.target;
 if(t.dataset.f){if(failed){failed=false;failureText=''}F[t.dataset.f]=t.type==='checkbox'?t.checked:t.value;if(t.dataset.f==='fullName'||t.dataset.f==='mobile'){participantCheck=null;participantCheckError='';clearTimeout(participantLookupTimer);participantLookupKey='';participantLookupTimer=setTimeout(async()=>{const name=normName(F.fullName),mobile=normMobile(F.mobile);if(name.length<2||!/^[6-9]\d{9}$/.test(mobile))return;const active=document.activeElement,activeId=active?.id;try{participantCheck=await svc.checkExistingParticipant(name,mobile);if(participantCheck.isTreasureHuntMember)F.acts=F.acts.filter(x=>x!=='hunt');await draw();if(activeId)document.getElementById(activeId)?.focus()}catch(error){participantCheckError=error.code==='RATE_LIMITED'?'Too many checks. Please wait and try again.':'Could not check payment status. Please try again.';const activeNow=document.activeElement;const id=activeNow?.id;await draw();if(id)document.getElementById(id)?.focus()}},900)}if(t.dataset.f==='department'){F.year='';draw()} if(E[t.dataset.f]){delete E[t.dataset.f]}}
 else if(t.dataset.m!==undefined){F.members[+t.dataset.m][t.dataset.k]=t.value;if(t.dataset.k==='department')draw()}
 else if(t.dataset.a){A[t.dataset.a]=t.value;clearTimeout(filterTimer);filterTimer=setTimeout(async()=>{try{A.regs=await svc.list({search:A.q,department:A.dept,year:A.year,activityCode:A.act});if(route()==='admin-registrations')$('#tbl').innerHTML=tbl()}catch(error){if(route()==='admin-registrations')$('#tbl').innerHTML=backendErrorPanel(error)}},250)}
 else if(t.dataset.e){EM[t.dataset.e]=t.value;if(t.dataset.e==='department'){const f=t.id;$('#modal [role=dialog]').innerHTML=editForm();const n=document.getElementById(f);n&&n.focus()}}
 else if(t.dataset.ea){const k=t.dataset.ea;EM.selectedActivities=t.checked?[...EM.selectedActivities,k]:EM.selectedActivities.filter(x=>x!==k)}});
document.addEventListener('submit',async e=>{e.preventDefault();const id=e.target.id;
 if(id==='rf'){submit();}
 if(id==='lf'){const b=e.target.querySelector('button.btn-p');b.disabled=true;try{await svc.login($('#l-e').value.trim(),$('#l-p').value);go('admin')}catch(error){b.disabled=false;$('#lerr').textContent=apiErrorMessage(error,'Sign-in failed. Please try again.')}}
 if(id==='asf'){const b=e.target.querySelector('button.btn-p'),msg=$('#as-msg');b.disabled=true;msg.className='text-sm mt-3 text-slate-600';msg.textContent='Sending secure invitation…';try{await svc.sendAdminSetupInvite();msg.className='text-sm mt-3 text-emerald-700';msg.textContent='Invitation sent. Check the approved admin email inbox and spam folder.'}catch(error){msg.className='text-sm mt-3 text-red-600';msg.textContent=error.code==='ADMIN_ACCOUNT_EXISTS'?'An admin account already exists. Use Forgot password to recover it.':'Could not send the invitation. Please try again later.'}finally{b.disabled=false}}
 if(id==='af'){const b=e.target.querySelector('button.btn-p'),msg=$('#af-msg');b.disabled=true;msg.className='text-sm mt-3 text-slate-600';msg.textContent='Sending reset link…';try{await svc.requestPasswordReset($('#af-email').value);msg.textContent='If this email belongs to an admin account, a password reset link has been sent. Check your inbox and spam folder.';msg.className='text-sm mt-3 text-emerald-700'}catch(error){msg.textContent=error.code==='RESET_EMAIL_RATE_LIMITED'?'Too many reset emails were requested. Please wait before trying again.':'Could not send the reset email. Please try again later.';msg.className='text-sm mt-3 text-red-600'}finally{b.disabled=false}}
 if(id==='arp'){const b=e.target.querySelector('button.btn-p'),msg=$('#arp-msg'),p=$('#arp-p').value,c=$('#arp-c').value;if(p.length<10){msg.textContent='Use at least 10 characters.';return}if(p!==c){msg.textContent='Passwords do not match.';return}b.disabled=true;try{await svc.updateAdminPassword(p);go('admin-login');toast('Password updated. Sign in with your new password.')}catch(error){msg.textContent='Reset link is invalid or expired. Request a new password reset link.';b.disabled=false}}
 if(id==='sf'){const g=i=>document.getElementById(i),o=fromInp(g('s-o').value),d=fromInp(g('s-dl').value);
  if(o&&d&&d<=o){g('serr').textContent='The deadline must be later than the opening date.';return}
  if(!g('s-n').value.trim()){g('serr').textContent='Enter an event name.';return}
  try{await svc.updateSettings({eventName:g('s-n').value.trim(),tagline:g('s-t').value.trim(),eventDate:fromInp(g('s-d').value),venue:g('s-v').value.trim(),description:g('s-ds').value.trim(),registrationEnabled:g('s-e').checked,registrationOpensAt:o,registrationDeadline:d});g('serr').textContent='';toast('Settings saved')}catch(error){g('serr').textContent=apiErrorMessage(error,'Settings could not be saved. Try again.')}}
 if(id==='ef'){const e2=EM;if(!normName(e2.fullName)){$('#eerr').textContent='Enter a full name.';return}
  if(!normMobile(e2.mobile)){$('#eerr').textContent='Enter a valid 10-digit mobile number.';return}
  if(!e2.selectedActivities.length){$('#eerr').textContent='Select at least one activity.';return}
  try{const u=await svc.update(e2.registrationId,{fullName:normName(e2.fullName),department:e2.department,customDepartment:e2.department==='Other'?e2.customDepartment:undefined,year:e2.year,mobile:normMobile(e2.mobile),email:e2.email,selectedActivities:e2.selectedActivities});
   A.regs=A.regs.map(r=>r.registrationId===u.registrationId?u:r);closeModal();$('#tbl').innerHTML=tbl();toast('Registration updated')}catch{$('#eerr').textContent='Could not save. The mobile number may already be registered.'}}});
document.addEventListener('keydown',e=>{const m=$('#modal [role=dialog]');if(!m)return;
 if(e.key==='Escape')closeModal();
 if(e.key==='Tab'){const f=[...m.querySelectorAll('input,select,button,textarea')].filter(x=>!x.disabled);if(!f.length)return;const a=f[0],z=f[f.length-1];
  if(e.shiftKey&&document.activeElement===a){e.preventDefault();z.focus()}else if(!e.shiftKey&&document.activeElement===z){e.preventDefault();a.focus()}}});
// Supabase may replace the requested URL fragment with its auth tokens. Do not let
// the normal hash router render the login page while that callback is being processed.
supabaseClient.auth.onAuthStateChange((event,session)=>{
 if(event==='PASSWORD_RECOVERY'&&session){
  history.replaceState(null,'',location.pathname+location.search+'#admin-reset-password');
  draw();
 }
});
// Handle a recovery session already restored before this page's first render.
(async()=>{
 const h=location.hash.slice(1);
 if(/(?:^|&)type=recovery(?:&|$)/.test(h)){
  const {data}=await supabaseClient.auth.getSession();
  if(data?.session){history.replaceState(null,'',location.pathname+location.search+'#admin-reset-password');}
 }
 draw();
})();
