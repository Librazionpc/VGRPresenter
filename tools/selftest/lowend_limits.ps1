# tools/selftest/lowend_limits.ps1 — make THIS machine behave like a modest one, for one process.
#
# A fast PC hides a stall a church laptop shows (an 8 GB, 2-4 core machine with a browser open). This squeezes one
# running process down to that size, so a load test sees what that laptop sees:
#   -Cores N          the process may only run on the first N logical CPUs (its affinity mask), like a dual-core i3;
#   -WorkingSetMB M   a HARD cap on the process's physical memory: past it Windows pages the process's own memory
#                     out, as an 8 GB machine does once Windows, a browser and the app share it.
# Run it on the app and on each CPU burner (same -Cores) so they compete for the same few cores.
#
#   powershell -NoProfile -File tools/selftest/lowend_limits.ps1 -ProcessId 1234 -Cores 2 -WorkingSetMB 700
param(
    [Parameter(Mandatory = $true)][int]$ProcessId,
    [int]$Cores = 0,
    [int]$WorkingSetMB = 0
)
$ErrorActionPreference = 'Stop'
$p = Get-Process -Id $ProcessId
if ($Cores -gt 0) {
    $all = [Environment]::ProcessorCount
    $n = [Math]::Min($Cores, $all)
    $mask = [int64]0
    for ($i = 0; $i -lt $n; $i++) { $mask = $mask -bor ([int64]1 -shl $i) }
    $p.ProcessorAffinity = [IntPtr]$mask
    Write-Output ("LOWEND: pid {0} limited to {1} of {2} logical CPUs (mask 0x{3:X})" -f $ProcessId, $n, $all, $mask)
}
if ($WorkingSetMB -gt 0) {
    Add-Type -Namespace LowEnd -Name Native -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool SetProcessWorkingSetSizeEx(IntPtr hProcess, UIntPtr min, UIntPtr max, uint flags);
'@
    # QUOTA_LIMITS_HARDWS_MIN_DISABLE (0x2) | QUOTA_LIMITS_HARDWS_MAX_ENABLE (0x4)
    $max = [UIntPtr]([uint64]$WorkingSetMB * 1MB)
    $min = [UIntPtr]([uint64]64 * 1MB)
    if (-not [LowEnd.Native]::SetProcessWorkingSetSizeEx($p.Handle, $min, $max, 0x6)) {
        $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        Write-Output ("LOWEND: working-set cap FAILED for pid {0} (Win32 error {1})" -f $ProcessId, $err)
        exit 1
    }
    Write-Output ("LOWEND: pid {0} physical memory capped at {1} MB (the rest pages)" -f $ProcessId, $WorkingSetMB)
}
