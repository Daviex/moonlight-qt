// Link against the pinned player's mlxr_ui and mlxr_xrcore.
#include "settings.h"
#include <stdio.h>

int main(void)
{
    int count;
    const SettingDesc* table = settings_table(&count);
    for (int i = 0; i < count; i++) {
        const SettingDesc* d = &table[i];
        if (d->type == SET_STR) continue;
        printf("%s/%s %d %d ", d->section, d->key, d->min, d->max);
        if (d->type == SET_ENUM) {
            printf("\"%s\"", d->names[d->def]);
            for (int k = 0; k < d->nnames; k++) printf(" %s", d->names[k]);
        }
        else printf("%d", d->def);
        puts("");
    }
    return 0;
}
