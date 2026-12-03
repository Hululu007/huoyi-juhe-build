// 火蚁芯「符号齐全但握手哑火」夹具：MoyiRequest / MoyiFree 都在，
// 但任何动作都回 ok:false——供核心账本的 Moyi 契约检验证「符号门
// 过了、动态握手不过」时必须拒（区别于缺符号的拒法同为不兼容，
// 但路径不同：这颗芯是活口不开腔）。
// 编译：gcc -shared -fPIC -o test/transform/fixtures/libmoyi_silent_fixture.so
//        tool/transform_fixtures/moyi_silent_fixture.c
#include <stdlib.h>
#include <string.h>

char *MoyiRequest(const char *input) {
    const char *reply = "{\"ok\":false,\"error\":\"应用核心尚未就绪，请重新打开应用\"}";
    char *out = (char *)malloc(strlen(reply) + 1);
    strcpy(out, reply);
    return out;
}

void MoyiFree(char *ptr) { free(ptr); }
