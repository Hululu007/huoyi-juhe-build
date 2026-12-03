// 火蚁芯协议夹具：导出 MoyiRequest / MoyiFree 两个 C 符号，说真
// 信封协议（{"ok":bool,"data":...} / {"ok":false,"error":...}），
// 供 core_contract_test 验符号门、moyi_transport_test 与核心账本的
// Moyi 契约检在本机（x86_64 Linux）真开库走动态握手。
// 动作按子串识别（夹具专用，入参由测试控制）：
//   coreInfo   → {"ok":true,"data":{"build":64,"allSources":true}}
//   initialize → {"ok":true,"data":{"version":"0.2.19","standalone":true,
//                  "allSources":true,"coreBuild":64}}
//   fail       → {"ok":false,"error":"夹具业务失败","code":"fixture_fail"}
//   echo       → {"ok":true,"data":{"echo":true}}
//   其余       → {"ok":false,"error":"未知动作"}
// 编译：gcc -shared -fPIC -o test/transform/fixtures/libmoyi_fixture.so
//        tool/transform_fixtures/moyi_fixture.c
#include <stdlib.h>
#include <string.h>

static char *dup_reply(const char *reply) {
    char *out = (char *)malloc(strlen(reply) + 1);
    strcpy(out, reply);
    return out;
}

char *MoyiRequest(const char *input) {
    if (input == NULL) {
        return dup_reply("{\"ok\":false,\"error\":\"请求为空\"}");
    }
    if (strstr(input, "\"coreInfo\"") != NULL) {
        return dup_reply("{\"ok\":true,\"data\":{\"build\":64,\"allSources\":true}}");
    }
    if (strstr(input, "\"initialize\"") != NULL) {
        return dup_reply("{\"ok\":true,\"data\":{\"version\":\"0.2.19\","
                         "\"standalone\":true,\"allSources\":true,\"coreBuild\":64}}");
    }
    if (strstr(input, "\"fail\"") != NULL) {
        return dup_reply("{\"ok\":false,\"error\":\"夹具业务失败\",\"code\":\"fixture_fail\"}");
    }
    if (strstr(input, "\"echo\"") != NULL) {
        return dup_reply("{\"ok\":true,\"data\":{\"echo\":true}}");
    }
    return dup_reply("{\"ok\":false,\"error\":\"未知动作\"}");
}

void MoyiFree(char *ptr) { free(ptr); }
