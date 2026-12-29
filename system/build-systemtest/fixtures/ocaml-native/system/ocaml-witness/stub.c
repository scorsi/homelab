#include <caml/mlvalues.h>
#include "hlab-cas.h"

uint32_t __wrap_hlab_cas_abi_version(void) {
    return HLAB_CAS_ABI_VERSION + 1;
}

CAMLprim value witness_abi(value unused) {
    (void)unused;
    return Val_int(hlab_cas_abi_version());
}

CAMLprim value witness_header_abi(value unused) {
    (void)unused;
    return Val_int(HLAB_CAS_ABI_VERSION);
}
