/* GPL-2.0-or-later. Read-only, bounded 0.2.x presentation projection. */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "m2_presentation.h"
#include "m1_observer.h"
#include "doomstat.h"
#include "p_local.h"
#include "r_state.h"
#include "r_sky.h"
#include "d_items.h"
#include "a11y.h"
extern int m0_is_active(void), M1_IntermissionStage(void), M2_PaletteIndex(void);
extern int numtextures, numflats, skyflatnum, finalestage;
extern unsigned int finalecount;
extern gameaction_t gameaction;
static const char *error_text = "";
const char *m2_presentation_error(void) { return error_text; }
const char *m2_presentation_info(void) {
    return "{\"ok\":true,\"schema\":2,\"abi\":2,\"byte_order\":\"little\",\"word_bytes\":8,\"header_bytes\":320,\"max_bytes\":67108864,\"magic\":843468877,\"demo_schema\":1,\"demo_modes\":[\"playdemo\",\"timedemo\"],\"player_fields\":{\"extralight\":41,\"effective_extralight\":42},\"lighting\":{\"lightlevel_per_step\":16,\"effective_extralight\":\"weapon_flash_gated_plus_accessibility\"},\"sections\":["
      "{\"name\":\"player\",\"header_index\":18,\"stride_bytes\":384},"
      "{\"name\":\"entities\",\"header_index\":20,\"stride_bytes\":192},"
      "{\"name\":\"sectors\",\"header_index\":22,\"stride_bytes\":72},"
      "{\"name\":\"sides\",\"header_index\":24,\"stride_bytes\":40},"
      "{\"name\":\"lines\",\"header_index\":26,\"stride_bytes\":24},"
      "{\"name\":\"texture_translation\",\"header_index\":28,\"stride_bytes\":8},"
      "{\"name\":\"flat_translation\",\"header_index\":30,\"stride_bytes\":8},"
      "{\"name\":\"flow\",\"header_index\":32,\"stride_bytes\":128}]}";
}
static void word(uint8_t *out, size_t index, int64_t value) {
    uint64_t bits=(uint64_t)value; int i;
    for(i=0;i<8;i++) out[index*8+i]=(uint8_t)(bits>>(8*i));
}
static void words(uint8_t *out,size_t *at,const int64_t *values,size_t count) {
    size_t i;for(i=0;i<count;i++)word(out,(*at)++,values[i]);
}
int m2_presentation_frame(uint8_t *out,int capacity) {
    int valid,i,entities=0,order=0;size_t at=0;thinker_t *th;
    int64_t head[M2_HEADER_WORDS]={0}, player[48]={0};
    int64_t counts[8], strides[8]={48,24,9,5,3,1,1,16};
    uint64_t bytes=M2_HEADER_WORDS*8;player_t *p; mobj_t *mo;
    error_text="";
    if(!m0_is_active()){error_text="NO_ACTIVE_SESSION";return -1;}
    if(!m1_observer_ok()){error_text=m1_observer_error();return -1;}
    if(capacity<0 || (!out && capacity!=0)){error_text="INVALID_CAPACITY";return -1;}
    valid=m1_world_valid();
    if(valid)for(th=thinkercap.next;th!=&thinkercap;th=th->next)
        if(th->function.acp1==(actionf_p1)P_MobjThinker)entities++;
    counts[0]=1;counts[1]=entities;counts[2]=valid?numsectors:0;
    counts[3]=valid?numsides:0;counts[4]=valid?numlines:0;
    counts[5]=numtextures;counts[6]=numflats;counts[7]=1;
    for(i=0;i<8;i++) {
        if(counts[i]<0 || (uint64_t)counts[i]>(M2_FRAME_MAX-bytes)/(strides[i]*8)) {
            error_text="PRESENTATION_CAPACITY";return -1;
        }
        head[18+2*i]=(int64_t)bytes;head[19+2*i]=counts[i];bytes+=counts[i]*strides[i]*8;
    }
    if(!out)return (int)bytes;
    if((uint64_t)capacity<bytes){error_text="BUFFER_TOO_SMALL";return -1;}
    head[0]=M2_FRAME_MAGIC;head[1]=M2_FRAME_VERSION;head[2]=(int64_t)bytes;head[3]=M2_HEADER_WORDS*8;
    head[4]=(int64_t)m1_world_epoch();head[5]=gametic;head[6]=leveltime;head[7]=valid;
    head[8]=gamestate;head[9]=gameaction;head[10]=paused;head[11]=m1_is_paused();
    head[12]=gameepisode;head[13]=gamemap;head[14]=gameskill;
    head[15]=skyflatnum;head[16]=skytexture;head[34]=M2_PaletteIndex();
    words(out,&at,head,M2_HEADER_WORDS);
    p=&players[consoleplayer];mo=valid?p->mo:NULL;
    player[0]=(int64_t)m1_entity_id(mo);player[1]=p->health;player[2]=p->armorpoints;
    player[3]=p->armortype;player[4]=p->readyweapon;player[5]=p->pendingweapon;
    player[6]=p->playerstate;player[7]=p->backpack;player[8]=p->damagecount;player[9]=p->bonuscount;
    if(mo){player[10]=mo->x;player[11]=mo->y;player[12]=mo->z;player[13]=(uint32_t)mo->angle;}
    player[14]=(p->readyweapon>=0 && p->readyweapon<NUMWEAPONS)?weaponinfo[p->readyweapon].ammo:am_noammo;
    player[15]=player[14]>=0 && player[14]<NUMAMMO?p->ammo[player[14]]:-1;
    player[16]=player[14]>=0 && player[14]<NUMAMMO?p->maxammo[player[14]]:-1;
    for(i=0;i<NUMAMMO;i++){player[17+i]=p->ammo[i];player[21+i]=p->maxammo[i];}
    for(i=0;i<NUMCARDS;i++)if(p->cards[i])player[25]|=INT64_C(1)<<i;
    player[26]=p->attackdown;player[27]=p->usedown;player[28]=p->viewheight;
    player[29]=p->killcount;player[30]=p->itemcount;player[31]=p->secretcount;
    for(i=0;i<NUMWEAPONS;i++)player[32+i]=weaponinfo[i].ammo;
    /* Same native light steps as R_SetupFrame, without reading its potentially
     * stale render globals when no world is active. Each step corresponds to
     * 16 sector lightlevel units in both paletted lighting modes. */
    if(mo){player[41]=p->extralight;player[42]=(int64_t)(a11y_weapon_flash?p->extralight:0)+a11y_extra_lighting;}
    words(out,&at,player,48);
    if(valid)for(th=thinkercap.next;th!=&thinkercap;th=th->next,order++)if(th->function.acp1==(actionf_p1)P_MobjThinker){
        mobj_t *m=(void*)th;
        int64_t row[24]={(int64_t)m1_entity_id(m),order,m->type,m->state?m->state-states:-1,m->tics,
          m->x,m->y,m->z,m->momx,m->momy,m->momz,(uint32_t)m->angle,m->radius,m->height,m->floorz,m->ceilingz,
          m->sprite,m->frame,(uint32_t)m->flags,m->health,m->subsector?m->subsector->sector-sectors:-1,m->interp?1:0,0,0};
        words(out,&at,row,24);
    }
    if(valid)for(i=0;i<numsectors;i++){
        sector_t *s=&sectors[i];int64_t row[9]={s->floorheight,s->ceilingheight,s->lightlevel,s->floorpic,s->ceilingpic,s->special,s->tag,s->sky,s->oldspecial};words(out,&at,row,9);
    }
    if(valid)for(i=0;i<numsides;i++){
        side_t *s=&sides[i];int64_t row[5]={s->textureoffset,s->rowoffset,s->toptexture,s->bottomtexture,s->midtexture};words(out,&at,row,5);
    }
    if(valid)for(i=0;i<numlines;i++){
        line_t *l=&lines[i];int64_t row[3]={l->flags,l->special,l->tag};words(out,&at,row,3);
    }
    for(i=0;i<numtextures;i++)word(out,at++,texturetranslation[i]);
    for(i=0;i<numflats;i++)word(out,at++,flattranslation[i]);
    {int64_t row[16]={gamestate==GS_INTERMISSION?M1_IntermissionStage():-1,gamestate==GS_FINALE?finalestage:-1,
      gamestate==GS_FINALE?finalecount:0,wminfo.epsd,wminfo.last,wminfo.next,wminfo.didsecret,
      wminfo.maxkills,wminfo.maxitems,wminfo.maxsecret,wminfo.partime,wminfo.totaltimes,
      wminfo.plyr[consoleplayer].skills,wminfo.plyr[consoleplayer].sitems,wminfo.plyr[consoleplayer].ssecret,wminfo.plyr[consoleplayer].stime};words(out,&at,row,16);}
    if(at*8!=bytes){error_text="LAYOUT_INTERNAL_MISMATCH";return -1;}
    return (int)bytes;
}
