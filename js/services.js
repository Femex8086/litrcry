const supabaseClient=window.supabase.createClient('https://irkndpnqkextbcbgypdi.supabase.co','sb_publishable_vNgNoDaOPvrdOsvGhp9-tA_qwurOFD4',{auth:{persistSession:true,autoRefreshToken:true,detectSessionInUrl:true,flowType:'implicit'}});
/* ---------- server API client ----------
   No route is assumed to exist. Cloudflare Pages must inject a reviewed
   window.DIQ_API_ROUTES map before this file is loaded. Missing routes fail
   closed; this module never fabricates successful responses or local sessions.
*/
class ApiError extends Error {
 constructor(code='REQUEST_FAILED',status=0){super(code);this.name='ApiError';this.code=code;this.status=status}
}

function apiRoute(name,params={}){
 const routes=window.DIQ_API_ROUTES;
 let path=routes&&routes[name];
 if(typeof path!=='string'||!path.startsWith('/')||path.startsWith('//')||path.includes('\\'))throw new ApiError('BACKEND_NOT_CONFIGURED');
 for(const [key,value] of Object.entries(params))path=path.replace(`:${key}`,encodeURIComponent(String(value)));
 if(/:[A-Za-z][A-Za-z0-9_]*/.test(path))throw new ApiError('BACKEND_NOT_CONFIGURED');
 if(new URL(path,window.location.origin).origin!==window.location.origin)throw new ApiError('BACKEND_NOT_CONFIGURED');
 return path;
}

async function apiRequest(routeName,{method='GET',params={},query,body,responseType='json'}={}){
 const supported=['publicSettings','activeActivities','participantRegistration','teamRegistration','adminSession','adminOverview','adminRegistrations','adminRegistration','adminRegistrationUpdate','adminRegistrationCancel','adminSettingsUpdate','adminBootstrap','adminCsvExport','participantStatus','feeQuote','paymentSubmission','adminPayments','adminPaymentVerify','adminPaymentReject'];
 if(!supported.includes(routeName))throw new ApiError('BACKEND_NOT_CONFIGURED');
 const endpoint='https://irkndpnqkextbcbgypdi.supabase.co/functions/v1/diq-api';
 const headers={Accept:'application/json','Content-Type':'application/json','apikey':'sb_publishable_vNgNoDaOPvrdOsvGhp9-tA_qwurOFD4'};
 const {data:authData}=await supabaseClient.auth.getSession();
 if(authData?.session?.access_token)headers.Authorization='Bearer '+authData.session.access_token;
 let response;
 try{
  response=await fetch(endpoint,{method:'POST',headers,cache:'no-store',body:JSON.stringify({action:routeName,method,params,query,body})});
 }catch{throw new ApiError('NETWORK_ERROR')}
 let payload;
 try{payload=await response.json()}catch{throw new ApiError('INVALID_SERVER_RESPONSE',response.status)}
 if(!response.ok||payload?.ok===false)throw new ApiError(typeof payload?.code==='string'?payload.code:'REQUEST_FAILED',response.status);
 return payload;
}
function mapSettings(raw){
 const x=raw?.event_settings||raw;
 if(!x||typeof x!=='object'||typeof x.event_name!=='string'||typeof x.registration_enabled!=='boolean')throw new ApiError('INVALID_SERVER_RESPONSE');
 const date=value=>value?new Date(value):null;
 return{eventName:x.event_name,tagline:x.tagline||'',eventDate:date(x.event_starts_at),venue:x.venue||'',description:x.description||'',contactDetails:x.contact_details||'',registrationEnabled:x.registration_enabled,registrationOpensAt:date(x.registration_opens_at),registrationDeadline:date(x.registration_deadline)};
}

function mapActivities(raw){
 const rows=Array.isArray(raw)?raw:raw?.activities;
 if(!Array.isArray(rows))throw new ApiError('INVALID_SERVER_RESPONSE');
 return rows.map(row=>{
  const code=row?.code;
  const name=code==='react'?ACT.react.n:(row?.display_name||row?.name);
  if(!code||!ACT[code]||typeof name!=='string')throw new ApiError('INVALID_SERVER_RESPONSE');
  return{code,name};
 });
}

function mapRegistration(x){
 if(!x||typeof x!=='object')throw new ApiError('INVALID_SERVER_RESPONSE');
 const team=x.team||x.treasure_hunt_team;
 const members=Array.isArray(team?.members)?team.members.map(m=>({fullName:m.full_name||m.fullName||'',mobile:m.mobile||'',isLeader:Boolean(m.is_leader??m.isLeader)})):[];
 const result={
  registrationId:x.registration_code||x.registration_id||x.registrationId||'',
  fullName:x.full_name||x.fullName||'',mobile:x.mobile||'',email:x.email||'',
  department:x.department||'',year:x.year||'',status:x.status,
  createdAt:new Date(x.registered_at||x.created_at||x.createdAt),
  selectedActivities:x.activities||x.activity_codes||x.selectedActivities||[],
  treasureHuntTeam:team?{teamName:team.name||team.team_name||team.teamName||'',members}:null
 };
 if(!result.registrationId||!result.fullName||!normMobile(result.mobile)||!['registered','cancelled'].includes(result.status)||!Array.isArray(result.selectedActivities)||Number.isNaN(result.createdAt.getTime())||(team&&members.length!==2))throw new ApiError('INVALID_SERVER_RESPONSE');
 return result;
}

function mapRegistrationReceipt(x,f,includeTeam){
 const id=x?.registration_code||x?.registration_id||x?.registrationId;
 if(typeof id!=='string'||!id)throw new ApiError('INVALID_SERVER_RESPONSE');
 const receipt={registrationId:id,selectedActivities:f.selectedActivities};
 if(includeTeam){const t=f.treasureHuntTeam;receipt.treasureHuntTeam={teamName:normName(t.teamName),members:t.members.map(m=>({fullName:normName(m.fullName),mobile:normMobile(m.mobile),isLeader:Boolean(m.isLeader)}))}}
 return receipt;
}

function registrationBody(f){
 const team=f.treasureHuntTeam;
 const second=team?.members?.find(m=>!m.isLeader);
 return{
  full_name:normName(f.fullName),mobile:normMobile(f.mobile),email:f.email||null,
  department:f.department==='Other'?(f.customDepartment||'Other'):f.department,
  year:f.year,activity_codes:f.selectedActivities,
  team_name:team?.teamName||null,
  second_member:second?{full_name:normName(second.fullName),mobile:normMobile(second.mobile)}:null
 };
}

function adminRegistrationBody(p){return{
 full_name:normName(p.fullName),mobile:normMobile(p.mobile),email:p.email||null,
 department:p.department==='Other'?(p.customDepartment||'Other'):p.department,
 year:p.year,activity_codes:p.selectedActivities
}}

const svc={
 async checkExistingParticipant(fullName,mobile){
  const response=await fetch('https://irkndpnqkextbcbgypdi.supabase.co/functions/v1/diq-participant-check',{
   method:'POST',headers:{'Content-Type':'application/json','apikey':'sb_publishable_vNgNoDaOPvrdOsvGhp9-tA_qwurOFD4'},
   body:JSON.stringify({full_name:normName(fullName),mobile:normMobile(mobile)})
  });
  let result;try{result=await response.json()}catch{throw new ApiError('INVALID_SERVER_RESPONSE',response.status)}
  if(!response.ok||result?.ok!==true)throw new ApiError(result?.code||'LOOKUP_FAILED',response.status);
  return{alreadyRegistered:Boolean(result.already_registered),identityMismatch:Boolean(result.identity_mismatch),isTreasureHuntMember:Boolean(result.is_treasure_hunt_member),feeCovered:Boolean(result.fee_covered)};
 },
 async getSettings(){return mapSettings(await apiRequest('publicSettings'))},
 async getActivities(){return mapActivities(await apiRequest('activeActivities'))},
 async registerParticipant(f){
  const result=await apiRequest('participantRegistration',{method:'POST',body:registrationBody(f)});
  return mapRegistrationReceipt(result,f,false);
 },
 async registerTreasureHuntTeam(f){
  const second=f.treasureHuntTeam?.members?.find(m=>!m.isLeader);
  if(!second||!normName(second.fullName)||!normMobile(second.mobile)||normMobile(second.mobile)===normMobile(f.mobile))throw new ApiError('INVALID_TEAM');
  const result=await apiRequest('teamRegistration',{method:'POST',body:registrationBody(f)});
  return mapRegistrationReceipt(result,f,true);
 },
 async create(f){return f.selectedActivities.includes('hunt')?this.registerTreasureHuntTeam(f):this.registerParticipant(f)},
 async checkRegistrationPaymentStatus(fullName,mobile){const result=await apiRequest('participantStatus',{method:'POST',body:{full_name:normName(fullName),mobile:normMobile(mobile)}});if(typeof result?.ok!=='boolean')throw new ApiError('INVALID_SERVER_RESPONSE');if(!result.ok)throw new ApiError(result.code||'REQUEST_UNAVAILABLE');return result},
 async quoteFee(fullName,mobile){const result=await apiRequest('feeQuote',{method:'POST',body:{full_name:normName(fullName),mobile:normMobile(mobile)}});if(result?.ok!==true||!Number.isFinite(Number(result.amount_rupees)))throw new ApiError(result?.code||'INVALID_SERVER_RESPONSE');return result},
 async submitUtrPayment({fullName,mobile,utr}){const result=await apiRequest('paymentSubmission',{method:'POST',body:{full_name:normName(fullName),mobile:normMobile(mobile),utr:String(utr||'').trim()}});if(result?.ok!==true||!result.payment_id||result.status!=='pending')throw new ApiError(result?.code||'INVALID_SERVER_RESPONSE');return result},
 async login(email,password){
  const {data,error}=await supabaseClient.auth.signInWithPassword({email:String(email||'').trim().toLowerCase(),password:String(password||'')});
  if(error)throw new ApiError('AUTHENTICATION_FAILED');
  const session=data?.session;
  if(!session)throw new ApiError('AUTHENTICATION_FAILED');
  try{const result=await apiRequest('adminSession');if(result?.authenticated!==true)throw new ApiError('NOT_AUTHORIZED');}
  catch(error){await supabaseClient.auth.signOut();throw error;}
  return true;
 },
 async sendAdminSetupInvite(){const result=await apiRequest('adminBootstrap',{method:'POST',body:{email:'farismc563@gmail.com'}});if(result?.ok!==true)throw new ApiError(result?.code||'SETUP_EMAIL_FAILED');return true},
 async getAdminSession(){
  const {data}=await supabaseClient.auth.getSession();if(!data?.session)return false;
  try{const result=await apiRequest('adminSession');return result?.authenticated===true}
  catch(error){if(error.status===401||error.status===403||error.code==='NOT_AUTHORIZED')return false;throw error}
 },
 async logout(){await supabaseClient.auth.signOut()},
 async requestPasswordReset(email){
  const {error}=await supabaseClient.auth.resetPasswordForEmail(String(email||'').trim().toLowerCase(),{redirectTo:'https://cmptrliteracy.pages.dev/#admin-reset-password'});
  if(error){if(error.status===429||error.code==='over_email_send_rate_limit')throw new ApiError('RESET_EMAIL_RATE_LIMITED');throw new ApiError('RESET_EMAIL_FAILED')}
  return true;
 },
 async updateAdminPassword(password){
  const {data}=await supabaseClient.auth.getSession();
  if(!data?.session)throw new ApiError('RECOVERY_SESSION_INVALID');
  const {error}=await supabaseClient.auth.updateUser({password});
  if(error)throw new ApiError('PASSWORD_UPDATE_FAILED');
  await supabaseClient.auth.signOut();
  return true;
 },
 async uploadPaymentScreenshot({registrationCode,mobile,file}){
  if(!(file instanceof File)||file.size<1||file.size>5*1024*1024||!['image/jpeg','image/png','image/webp'].includes(file.type))throw new ApiError('INVALID_SCREENSHOT');
  const form=new FormData();form.append('registration_code',registrationCode);form.append('mobile',normMobile(mobile));form.append('file',file,file.name);
  let response;try{response=await fetch('https://irkndpnqkextbcbgypdi.supabase.co/functions/v1/diq-payment-screenshot',{method:'POST',headers:{'apikey':'sb_publishable_vNgNoDaOPvrdOsvGhp9-tA_qwurOFD4'},body:form})}catch{throw new ApiError('NETWORK_ERROR')}
  let result;try{result=await response.json()}catch{throw new ApiError('INVALID_SERVER_RESPONSE',response.status)}
  if(!response.ok||result?.ok!==true)throw new ApiError(result?.code||'SCREENSHOT_UPLOAD_FAILED',response.status);
  return true;
 },
 async getPaymentScreenshot(registrationCode){
  const {data}=await supabaseClient.auth.getSession();if(!data?.session?.access_token)throw new ApiError('NOT_AUTHORIZED');
  const response=await fetch('https://irkndpnqkextbcbgypdi.supabase.co/functions/v1/diq-payment-screenshot?registration_code='+encodeURIComponent(registrationCode),{headers:{'apikey':'sb_publishable_vNgNoDaOPvrdOsvGhp9-tA_qwurOFD4','Authorization':'Bearer '+data.session.access_token}});
  if(!response.ok)throw new ApiError('SCREENSHOT_NOT_AVAILABLE',response.status);
  return await response.blob();
 },
 async connectGoogleDrive(){
  const {data}=await supabaseClient.auth.getSession();
  if(!data?.session?.access_token)throw new ApiError('NOT_AUTHORIZED');
  let response;try{response=await fetch('https://irkndpnqkextbcbgypdi.supabase.co/functions/v1/diq-drive-oauth-callback',{method:'POST',headers:{'Content-Type':'application/json','apikey':'sb_publishable_vNgNoDaOPvrdOsvGhp9-tA_qwurOFD4','Authorization':'Bearer '+data.session.access_token},body:JSON.stringify({action:'start'})})}catch{throw new ApiError('NETWORK_ERROR')}
  let result;try{result=await response.json()}catch{throw new ApiError('INVALID_SERVER_RESPONSE',response.status)}
  if(!response.ok||result?.ok!==true||typeof result.authorization_url!=='string'||!result.authorization_url.startsWith('https://accounts.google.com/'))throw new ApiError(result?.code||'DRIVE_CONNECT_FAILED',response.status);
  return result.authorization_url;
 },
 async getOverview(){const result=await apiRequest('adminOverview');if(!result||!Number.isFinite(Number(result.registered_participants))||!result.activities||typeof result.activities!=='object')throw new ApiError('INVALID_SERVER_RESPONSE');return result},
 async list(filters={}){
  const all=[];const limit=250;let offset=0;
  while(true){
   const page=await apiRequest('adminRegistrations',{query:{search:filters.search,department:filters.department,year:filters.year,activity_code:filters.activityCode,limit,offset}});
   const rows=Array.isArray(page)?page:page?.items;
   if(!Array.isArray(rows))throw new ApiError('INVALID_SERVER_RESPONSE');
   all.push(...rows.map(mapRegistration));
   if(rows.length<limit)break;
   offset+=rows.length;
   if(offset>=250000)throw new ApiError('RESPONSE_LIMIT');
  }
  return all;
 },
 async getRegistration(id){return mapRegistration(await apiRequest('adminRegistration',{params:{id}}))},
 async update(id,p){return mapRegistration(await apiRequest('adminRegistrationUpdate',{method:'PATCH',params:{id},body:adminRegistrationBody(p)}))},
 async cancelRegistration(id){return apiRequest('adminRegistrationCancel',{method:'POST',params:{id},body:{}})},
 async listPayments(filters={}){return apiRequest('adminPayments',{query:filters})},
 async verifyPayment(id,amountReceived){return apiRequest('adminPaymentVerify',{method:'POST',params:{id},body:{amount_received:amountReceived}})},
 async rejectPayment(id,reason){return apiRequest('adminPaymentReject',{method:'POST',params:{id},body:{reason}})},
 async updateSettings(p){
  const result=await apiRequest('adminSettingsUpdate',{method:'PATCH',body:{event_name:p.eventName,tagline:p.tagline,venue:p.venue,description:p.description,registration_enabled:p.registrationEnabled,registration_opens_at:p.registrationOpensAt?.toISOString()||null}});
  return mapSettings(result);
 },
 async exportRegistrations(filters={}){return apiRequest('adminCsvExport',{query:filters,responseType:'text'})}
};

function apiErrorMessage(error,fallback='The request could not be completed. Please try again.'){
 const messages={
  BACKEND_NOT_CONFIGURED:'The secure backend is not configured yet.',
  NETWORK_ERROR:'The server could not be reached. Check your connection and try again.',
  INVALID_SERVER_RESPONSE:'The server returned an invalid response. Please try again later.',
  REGISTRATION_CLOSED:'Registration is currently closed.',
  REQUEST_UNAVAILABLE:'We could not verify those details. Check them and try again.',
  IDENTITY_REQUIRES_REVIEW:'We could not verify those details. Contact the event organizers.',
  INVALID_TEAM:'Enter the second participant’s name and a different valid mobile number.',
  INVALID_EMAIL:'Enter a valid email address or leave the email field empty.',
  INVALID_DETAILS:'Check your name, mobile number, department and year.',
  INVALID_ACTIVITIES:'Select at least one available activity.',
  ACTIVITY_UNAVAILABLE:'One of the selected activities is currently unavailable.',
  TEAM_REQUIRED:'Treasure Hunt requires a two-member team.',
  DUPLICATE_REGISTRATION:'This participant is already registered. Use the existing registration check.',
  ALREADY_IN_TEAM:'One of these participants is already assigned to a Treasure Hunt team.',
  AUTHENTICATION_FAILED:'Email or password is incorrect.',
  NOT_AUTHORIZED:'You are not authorized to perform this action.',
  REGISTRATION_NOT_FOUND:'This registration could not be found. Refresh the registrations list and try again.',
  CANCELLATION_FAILED:'The registration could not be cancelled. Please try again.'
 };
 return messages[error?.code]||fallback;
}
