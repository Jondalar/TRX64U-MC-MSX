// SPDX-License-Identifier: GPL-3.0-or-later
// S2 of the MSX core (docs/specs/msx-architecture.md 9.2, docs/specs/msx.md S2) in CI: `ci/lint.sh core:msx` builds and runs every app/tests/test_*.cc, and `ci/` is
// upstream's, so the machine bench (cores/msx/sim/machine/machine.sh) is started from here. Run from the repository root (ci/lint.sh does). No SDK, no library of the
// core is used; main() is this file's own.
//
// What runs is machine.sh --quick: msx_top in Verilator on an ideal memory, C-BIOS MSX1 loaded from the app's pack writer to its logo (frame hash), a short run of our Z80
// test program (the groups daa, alu_B, ini_ind, inir_indr, outi_outd, otir_otdr, ctrl_flow) against the signature of its independent model, and the same program on a model
// in which DAA and INI/OUTI are wrong, which must fail in exactly those groups. The whole bench (MSX2 and MSX2+ logos, the whole program on three machines) is
// `cores/msx/sim/machine/machine.sh` and takes about six minutes on a laptop; it runs on request, not in CI.
// Where there is no verilator, the test says so and passes (as the layer2 bench step of ci/lint.sh does).
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>

int main()
{
    if (system("command -v verilator > /dev/null 2>&1") != 0) {
        printf("(no verilator here: the machine bench of the MSX core did not run)\n");
        return 0;
    }
    if (system("command -v python3 > /dev/null 2>&1") != 0) {
        printf("FAIL no python3: the machine bench needs it\n");
        return 1;
    }
    const int rc = system("cores/msx/sim/machine/machine.sh --quick");
    if (rc == -1 || !WIFEXITED(rc) || WEXITSTATUS(rc) != 0) {
        printf("FAIL cores/msx/sim/machine/machine.sh --quick (status %d)\n", rc);
        return 1;
    }
    printf("ok   cores/msx/sim/machine/machine.sh --quick\n");
    return 0;
}
