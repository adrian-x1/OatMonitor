// One read per observation boundary. Requires the macOS SDK used by OatMonitor.
#include <libproc.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/resource.h>
#include <time.h>

int main(int argc, char **argv) {
    mach_timebase_info_data_t tb;
    mach_timebase_info(&tb);
    for (int i = 1; i < argc; i++) {
        int pid = atoi(argv[i]);
        struct rusage_info_v6 r = {0};
        if (proc_pid_rusage(pid, RUSAGE_INFO_V6, (rusage_info_t *)&r)) {
            perror("proc_pid_rusage");
            return 1;
        }
        // CPU time is in Mach ticks. Energy is CPU attribution in nanojoules.
        printf("%d,%llu,%llu,%.0f,%llu,%llu,%llu,%llu,%llu,%llu,%.0f\n",
               pid, r.ri_proc_start_abstime, clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW),
               (double)(r.ri_user_time + r.ri_system_time) * tb.numer / tb.denom,
               r.ri_energy_nj, r.ri_interrupt_wkups, r.ri_pkg_idle_wkups,
               r.ri_instructions, r.ri_resident_size, r.ri_phys_footprint,
               (double)(r.ri_user_ptime + r.ri_system_ptime) * tb.numer / tb.denom);
    }
    return 0;
}
