@echo off
setlocal
rem ----------------------------------------------------------------
rem Recipe: Windows Hypervisor Platform (WHPX) Enablement (Home & Pro)
rem ----------------------------------------------------------------

dism /online /Enable-Feature /FeatureName:HypervisorPlatform /All /NoRestart

endlocal
