// FRB 芯协议夹具：导出 frb_get_rust_content_hash（自报本树自研芯
// 指纹 107169241）与 frb_dart_fn_deliver_output，供
// core_contract_test 真开库验指纹门。另带桌面媒体三符号
// （fq_desktop_media_*）：账本的 FRB 契约检在桌面宿主上要查这
// 三个符号（本树真芯在桌面形态本就导出），S2 网关走账本对拍
// 时夹具须齐全，否则桌面宿主上会被判不兼容。
// 编译：gcc -shared -fPIC -o test/transform/fixtures/libfrb_fixture.so
//        tool/transform_fixtures/frb_fixture.c
#include <stdint.h>

int32_t frb_get_rust_content_hash(void) { return 107169241; }

void frb_dart_fn_deliver_output(void) {}

void fq_desktop_media_open(void) {}

void fq_desktop_media_free(void) {}

void fq_desktop_media_close(void) {}
