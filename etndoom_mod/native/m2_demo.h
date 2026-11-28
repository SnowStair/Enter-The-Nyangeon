#ifndef ETN_M2_DEMO_H
#define ETN_M2_DEMO_H
#include "m0_core.h"
M0_API int m2_create_demo(const char *iwad,const char *demo,const char *savedir,int mode);
M0_API int m2_demo_step(void);
M0_API int m2_demo_cancel(void);
M0_API const char *m2_demo_result(void);
int m2_demo_prepare(const char *path,int mode);
int m2_demo_mode(void);
int m2_demo_terminal(void);
const char *m2_demo_error(void);
void m2_demo_validate_buffer(const unsigned char *data,int length);
void m2_demo_started(void);
void m2_demo_tic(void);
void m2_demo_completed_level(void);
void m2_demo_observe_death(void);
void m2_demo_mark_finished(void);
void m2_demo_mark_error(const char *message);
void m2_demo_mark_cancelled(void);
void m2_demo_finished(void);
#endif
