// 火蚁芯协议夹具：导出 MoyiRequest / MoyiFree 两个 C 符号，
// 供 core_contract_test 在本机（x86_64 Linux）真开库验符号门。
// 编译：gcc -shared -fPIC -o test/transform/fixtures/libmoyi_fixture.so
//        tool/transform_fixtures/moyi_fixture.c
#include <stdlib.h>
#include <string.h>

char *MoyiRequest(const char *input) {
    const char *reply = "{\"ok\":true,\"fixture\":\"moyi\"}";
    char *out = (char *)malloc(strlen(reply) + 1);
    strcpy(out, reply);
    return out;
}

void MoyiFree(char *ptr) { free(ptr); }
