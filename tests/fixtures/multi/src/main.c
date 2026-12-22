#include "multi.h"
#include <stdio.h>
int main(void) {
    printf("%s|%s", plugin_name(), core_info());
    printf("|%g", core_value());
#ifdef HAVE_FANCY
    printf("|%s", fancy());
#endif
#ifdef MODERN
    printf("|modern");
#endif
    printf("\n");
    return 0;
}
