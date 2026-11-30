"""0.2.x 库内 demo 边界与只读观测，独立参考仍走上游退出语义。"""


def apply(dest, reference, replace):
    doom = dest / 'src/doom'
    if reference:
        return
    main = doom / 'd_main.c'
    replace(main, '\tD_DoomLoop ();  // never returns\n    }', '\tD_DoomLoop ();\n        return; /* 0.2.0: library demo initialization boundary. */\n    }', 2)
    game = doom / 'g_game.c'
    replace(game, '#include "doomdef.h"', '#include "doomdef.h"\n#include "m2_demo.h"')
    replace(game, '    lumplength = W_LumpLength(lumpnum);', '    lumplength = W_LumpLength(lumpnum);\n    if (m2_demo_mode()) m2_demo_validate_buffer(demobuffer, lumplength);')
    replace(game, '    if (*demo_p == DEMOMARKER) \n    {', '    if (*demo_p == DEMOMARKER) \n    {\n        if (m2_demo_mode()) m2_demo_finished();')
    replace(game, 'void G_DoCompleted (void) \n{ \n    int             i;', 'void G_DoCompleted (void) \n{ \n    int             i;\n    m2_demo_completed_level();')
    inter = doom / 'p_inter.c'
    replace(inter, '#include "doomdef.h"', '#include "doomdef.h"\n#include "m2_demo.h"')
    replace(inter, '\ttarget->player->playerstate = PST_DEAD;', '\ttarget->player->playerstate = PST_DEAD;\n        m2_demo_observe_death();')
    with (doom / 'st_stuff.c').open('a', encoding='utf-8') as stream:
        stream.write('\nint M2_PaletteIndex(void) { return st_palette; }\n')
