/* GPL-2.0-or-later. Outcome observation never changes gameplay. */
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include "m2_demo.h"
#include "m1_observer.h"
#include "doomstat.h"
#include "m_misc.h"
#include "SDL.h"
extern void m0_fail(const char *message);
static int mode,terminal,confirmed,initial_episode,initial_map,initial_skill;
static uint64_t executed,started_ms,finished_ms;
static char failure[1024],result[32768];
typedef struct {uint64_t world;int episode,map,tic,level_tics,state;} Outcome;
static Outcome completed[64],death;
static int completion_count,has_death;
static const char *validate(const unsigned char *p,size_t length) {
    size_t i;
    if(length<14 || length>64u*1024u*1024u)return "DEMO_LENGTH";
    if(p[0]!=109)return "DEMO_VERSION_UNSUPPORTED";
    if(p[1]>4 || p[2]<1 || p[2]>4 || p[3]<1 || p[3]>32)return "DEMO_HEADER_RANGE";
    if(p[4]||p[5]||p[6]||p[7]||p[8]||p[9]!=1||p[10]||p[11]||p[12])return "DEMO_SINGLE_PLAYER_REQUIRED";
    for(i=13;i<length;i+=4) {
        if(p[i]==128)return NULL;
        if(length-i<4)return "DEMO_TRUNCATED_COMMAND";
    }
    return "DEMO_MISSING_MARKER";
}
int m2_demo_prepare(const char *path,int requested_mode) {
    FILE *f;long length;unsigned char *data;const char *invalid;
    mode=0;terminal=0;confirmed=0;executed=0;completion_count=0;has_death=0;
    initial_episode=initial_map=initial_skill=0;failure[0]=0;started_ms=finished_ms=0;
    if(!path || !*path || (requested_mode!=1 && requested_mode!=2)) {strcpy(failure,"INVALID_DEMO_ARGUMENT");return -1;}
    f=M_fopen(path,"rb");if(!f){strcpy(failure,"DEMO_OPEN_FAILED");return -1;}
    if(fseek(f,0,SEEK_END) || (length=ftell(f))<14 || length>64*1024*1024 || fseek(f,0,SEEK_SET)) {
        fclose(f);strcpy(failure,"DEMO_LENGTH");return -1;
    }
    data=malloc((size_t)length);
    if(!data){fclose(f);strcpy(failure,"DEMO_ALLOCATION_FAILED");return -1;}
    if(fread(data,1,(size_t)length,f)!=(size_t)length){free(data);fclose(f);strcpy(failure,"DEMO_READ_FAILED");return -1;}
    fclose(f);invalid=validate(data,(size_t)length);
    if(!invalid){initial_skill=data[1];initial_episode=data[2];initial_map=data[3];}
    free(data);
    if(invalid){snprintf(failure,sizeof(failure),"%s",invalid);return -1;}
    mode=requested_mode;return 0;
}
int m2_demo_mode(void){return mode;}
int m2_demo_terminal(void){return terminal;}
const char *m2_demo_error(void){return failure;}
void m2_demo_validate_buffer(const unsigned char *data,int length) {
    const char *invalid=validate(data,length<0?0:(size_t)length);
    if(invalid)m0_fail(invalid);
    if(data[1]!=initial_skill || data[2]!=initial_episode || data[3]!=initial_map)m0_fail("DEMO_CHANGED_DURING_CREATE");
}
void m2_demo_started(void) {
    if(!demoplayback || gameskill!=initial_skill || gameepisode!=initial_episode || gamemap!=initial_map)m0_fail("DEMO_INITIALIZATION_MISMATCH");
    confirmed=1;started_ms=SDL_GetTicks64();
}
static Outcome outcome(void) {
    Outcome r={m1_world_epoch(),gameepisode,gamemap,gametic,leveltime,players[consoleplayer].playerstate};return r;
}
void m2_demo_observe_death(void) {
    if(mode && !terminal && !has_death && players[consoleplayer].playerstate==PST_DEAD){death=outcome();has_death=1;}
}
void m2_demo_tic(void){executed++;m2_demo_observe_death();}
void m2_demo_completed_level(void) {
    if(!mode || terminal)return;
    if(completion_count==64)m0_fail("DEMO_COMPLETION_CAPACITY");
    completed[completion_count++]=outcome();
}
void m2_demo_mark_finished(void){if(mode && !terminal){terminal=1;finished_ms=SDL_GetTicks64();}}
void m2_demo_mark_cancelled(void){if(mode && !terminal){terminal=2;finished_ms=SDL_GetTicks64();}}
void m2_demo_mark_error(const char *message) {
    if(mode && terminal!=3){terminal=3;finished_ms=SDL_GetTicks64();snprintf(failure,sizeof(failure),"%s",message);}
}
const char *m2_demo_result(void) {
    const char *reasons[]={"running","completed","cancelled","error"};
    size_t n;int i;char escaped[2048];size_t j=0;
    for(i=0;failure[i] && j<sizeof(escaped)-3;i++) {
        unsigned char ch=(unsigned char)failure[i];
        if(ch=='"'||ch=='\\')escaped[j++]='\\';
        escaped[j++]=ch<32?' ':(char)ch;
    }escaped[j]=0;
    n=(size_t)snprintf(result,sizeof(result),"{\"ok\":%s,\"schema\":1,\"mode\":\"%s\",\"active\":%s,\"terminal_reason\":\"%s\",\"executed_tics\":%llu,\"demoplayback_confirmed\":%s,\"initial_episode\":%d,\"initial_map\":%d,\"initial_skill\":%d,\"elapsed_ms\":%llu,\"error\":%s,\"completions\":[",terminal==3||!mode?"false":"true",mode==1?"playdemo":mode==2?"timedemo":"live",mode&&!terminal?"true":"false",mode?reasons[terminal]:"not_started",(unsigned long long)executed,confirmed?"true":"false",initial_episode,initial_map,initial_skill,(unsigned long long)(started_ms?(terminal?finished_ms:SDL_GetTicks64())-started_ms:0),failure[0]?"true":"null");
    for(i=0;i<completion_count;i++) {
        Outcome *r=&completed[i];n+=(size_t)snprintf(result+n,sizeof(result)-n,"%s{\"episode\":%d,\"map\":%d,\"world_epoch\":\"%llu\",\"gametic\":%d,\"level_tics\":%d,\"seconds\":%d}",i?",":"",r->episode,r->map,(unsigned long long)r->world,r->tic,r->level_tics,r->level_tics/35);
    }
    n+=(size_t)snprintf(result+n,sizeof(result)-n,"],\"first_death\":");
    if(has_death)n+=(size_t)snprintf(result+n,sizeof(result)-n,"{\"episode\":%d,\"map\":%d,\"world_epoch\":\"%llu\",\"gametic\":%d,\"state\":%d}",death.episode,death.map,(unsigned long long)death.world,death.tic,death.state);
    else n+=(size_t)snprintf(result+n,sizeof(result)-n,"null");
    snprintf(result+n,sizeof(result)-n,",\"error_message\":\"%s\"}",escaped);return result;
}
