// FRB 芯协议夹具：导出 frb_get_rust_content_hash（自报本树自研芯
// 指纹 107169241）与 frb_dart_fn_deliver_output，供
// core_contract_test 真开库验指纹门。
// 编译：gcc -shared -fPIC -o test/transform/fixtures/libfrb_fixture.so
//        tool/transform_fixtures/frb_fixture.c
#include <stdint.h>

int32_t frb_get_rust_content_hash(void) { return 107169241; }

void frb_dart_fn_deliver_output(void) {}
