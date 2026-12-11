@echo off
rem ===========================================================================
rem  flash_all.bat - Flash full stock firmware via fastboot (A/B, dynamic/super)
rem  *** THIS WIPES ALL USER DATA (factory reset) ***
rem
rem  Usage:
rem    flash_all.bat                  auto-detect the image folder (or ask)
rem    flash_all.bat "D:\rom\images"  use this folder
rem    (you can also drag-and-drop a folder onto this .bat)
rem
rem  Image folder auto-detection order (first one containing *.img wins):
rem    1. folder passed as argument
rem    2. current directory
rem    3. current directory\images
rem    4. script directory\images
rem    5. script directory
rem    6. otherwise you are asked to enter a path
rem
rem  Every partition whose <name>.img is missing is skipped automatically.
rem  A summary of found / skipped / unknown images is shown before flashing.
rem ===========================================================================
setlocal EnableExtensions EnableDelayedExpansion

rem ---- Configuration --------------------------------------------------------
rem Set to your device codename (fastboot getvar product) to block wrong-device
rem flashing. Leave empty to skip the check.
set "EXPECTED_PRODUCT="

rem Bootloader / SoC firmware (Qualcomm + MediaTek names). Flashed to both slots.
set "FIRMWARE_PARTS=xbl xbl_config abl aop aop_config tz hyp devcfg keymaster uefisecapp qupfw cpucp shrm imagefv featenabler bluetooth dsp modem multiimgoem lk tee gz scp sspm spmfw mcupm dpm md1img audio_dsp pi_img vcp"

rem Boot chain + AVB images. Flashed to both slots.
set "BOOT_PARTS=boot init_boot vendor_boot dtbo recovery pvmfw vbmeta vbmeta_system vbmeta_vendor"

rem Logical partitions inside super. Flashed from fastbootd (userspace fastboot).
set "LOGICAL_PARTS=system system_ext product vendor odm vendor_dlkm system_dlkm odm_dlkm"
rem ---------------------------------------------------------------------------

rem Prefer bundled platform-tools if present
if exist "%~dp0platform-tools\fastboot.exe" set "PATH=%~dp0platform-tools;%PATH%"
where fastboot >nul 2>&1 || (echo [ERROR] fastboot.exe not found. Put platform-tools next to this script or add it to PATH. & goto :fail)

echo.
echo ================================================================
echo   FULL STOCK FIRMWARE FLASH  -  ALL DATA WILL BE ERASED
echo ================================================================

rem ---- Locate image folder --------------------------------------------------
set "IMG="
if not "%~1"=="" (
    call :has_images "%~1"
    if errorlevel 1 (
        echo [WARN] No .img files in "%~1"
    ) else (
        set "IMG=%~f1"
    )
)
if not defined IMG call :try_dir "%CD%"
if not defined IMG call :try_dir "%CD%\images"
if not defined IMG call :try_dir "%~dp0images"
if not defined IMG call :try_dir "%~dp0."

:ask_dir
if not defined IMG (
    echo.
    echo No .img files found automatically.
    set "INPUT="
    set /p "INPUT=Enter the folder that contains the .img files (blank to quit): "
    if not defined INPUT (echo Aborted. & goto :end)
    set "INPUT=!INPUT:"=!"
    call :has_images "!INPUT!"
    if errorlevel 1 (
        echo [ERROR] No .img files in "!INPUT!"
    ) else (
        for %%I in ("!INPUT!") do set "IMG=%%~fI"
    )
    goto :ask_dir
)
rem strip trailing backslash (e.g. "D:\")
if "%IMG:~-1%"=="\" set "IMG=%IMG:~0,-1%"
echo.
echo Image folder: "%IMG%"

rem ---- Scan images and print plan -------------------------------------------
set "FOUND_FW=" & set "FOUND_BOOT=" & set "FOUND_LOGICAL=" & set "SKIPPED="
set "HAS_SUPER=0"
if exist "%IMG%\super.img" set "HAS_SUPER=1"

for %%P in (%FIRMWARE_PARTS%) do if exist "%IMG%\%%P.img" (set "FOUND_FW=!FOUND_FW! %%P") else (set "SKIPPED=!SKIPPED! %%P")
for %%P in (%BOOT_PARTS%)     do if exist "%IMG%\%%P.img" (set "FOUND_BOOT=!FOUND_BOOT! %%P") else (set "SKIPPED=!SKIPPED! %%P")
if "%HAS_SUPER%"=="0" (
    for %%P in (%LOGICAL_PARTS%) do if exist "%IMG%\%%P.img" (set "FOUND_LOGICAL=!FOUND_LOGICAL! %%P") else (set "SKIPPED=!SKIPPED! %%P")
)

rem .img files that are not in any list (will NOT be flashed)
set "KNOWN= %FIRMWARE_PARTS% %BOOT_PARTS% %LOGICAL_PARTS% super "
set "UNKNOWN="
for %%F in ("%IMG%\*.img") do (
    if "!KNOWN: %%~nF =!"=="!KNOWN!" set "UNKNOWN=!UNKNOWN! %%~nF"
)

echo.
echo   Firmware  (both slots):!FOUND_FW!
echo   Boot/AVB  (both slots):!FOUND_BOOT!
if "%HAS_SUPER%"=="1" (
    echo   Super                 : super  ^(contains system/vendor/product...^)
) else (
    echo   Logical   ^(fastbootd^) :!FOUND_LOGICAL!
)
if defined SKIPPED echo   Skipped ^(no image^)    :!SKIPPED!
if defined UNKNOWN echo   [WARN] Not flashed, unknown partition:!UNKNOWN!
if defined UNKNOWN echo          Add them to one of the lists at the top of the script if needed.

if not defined FOUND_FW if not defined FOUND_BOOT if not defined FOUND_LOGICAL if "%HAS_SUPER%"=="0" (
    echo.
    echo [ERROR] None of the known partitions have an image here. Nothing to flash.
    goto :fail
)

rem ---- Device checks --------------------------------------------------------
echo.
echo Looking for a device in bootloader fastboot mode...
set "SERIAL="
for /f "tokens=1" %%d in ('fastboot devices') do if not defined SERIAL set "SERIAL=%%d"
if not defined SERIAL (echo [ERROR] No fastboot device found. Boot into the bootloader ^(Power + Vol Down^) and check USB drivers. & goto :fail)
echo Device: %SERIAL%

set "PRODUCT="
for /f "tokens=2 delims=: " %%a in ('fastboot getvar product 2^>^&1 ^| findstr /b /c:"product:"') do set "PRODUCT=%%a"
echo Product: %PRODUCT%
if defined EXPECTED_PRODUCT if /i not "%PRODUCT%"=="%EXPECTED_PRODUCT%" (
    echo [ERROR] This package is for "%EXPECTED_PRODUCT%" but the device reports "%PRODUCT%".
    goto :fail
)

set "UNLOCKED="
for /f "tokens=2 delims=: " %%a in ('fastboot getvar unlocked 2^>^&1 ^| findstr /b /c:"unlocked:"') do set "UNLOCKED=%%a"
if /i not "%UNLOCKED%"=="yes" (
    echo [WARN] Bootloader does not report unlocked ^(got "%UNLOCKED%"^). Flashing will probably fail.
)

echo.
set /p "CONFIRM=Type YES to erase everything and flash: "
if /i not "%CONFIRM%"=="YES" (echo Aborted. & goto :end)

rem ---- Stage 1: bootloader fastboot -----------------------------------------
echo.
echo [1/4] Setting active slot to A...
fastboot --set-active=a || goto :fail

echo.
echo [2/4] Flashing firmware and boot images to both slots...
for %%P in (%FOUND_FW% %FOUND_BOOT%) do (
    call :flash_both %%P || goto :fail
)

rem ---- Stage 2: super / logical partitions ----------------------------------
echo.
echo [3/4] Flashing system partitions...
if "%HAS_SUPER%"=="1" (
    echo   - super
    fastboot flash super "%IMG%\super.img" || goto :fail
) else if defined FOUND_LOGICAL (
    echo Rebooting to fastbootd...
    fastboot reboot fastboot || goto :fail

    rem Remove leftover OTA snapshot (COW) partitions to free space in super
    for %%P in (%FOUND_LOGICAL%) do (
        fastboot delete-logical-partition %%P_a-cow >nul 2>&1
        fastboot delete-logical-partition %%P_b-cow >nul 2>&1
    )
    for %%P in (%FOUND_LOGICAL%) do (
        call :flash_logical %%P || goto :fail
    )

    echo Returning to bootloader...
    fastboot reboot bootloader || goto :fail
) else (
    echo   No super.img or logical images - skipped.
)

rem ---- Stage 3: wipe and reboot ---------------------------------------------
echo.
echo [4/4] Wiping user data...
fastboot erase metadata
fastboot -w || goto :fail

echo.
echo ================================================================
echo   Flash complete. Rebooting - first boot can take several minutes.
echo ================================================================
fastboot reboot
goto :end

rem ===========================================================================
:has_images
rem %1 = folder. errorlevel 0 if it contains at least one *.img
if not exist "%~1\" exit /b 1
dir /b /a-d "%~1\*.img" >nul 2>&1
exit /b %errorlevel%

:try_dir
if defined IMG exit /b 0
call :has_images "%~1"
if not errorlevel 1 set "IMG=%~f1"
exit /b 0

:flash_both
echo   - %~1
fastboot --slot=all flash %~1 "%IMG%\%~1.img"
if errorlevel 1 (echo [ERROR] Failed to flash %~1 & exit /b 1)
exit /b 0

:flash_logical
echo   - %~1 (logical)
fastboot flash %~1 "%IMG%\%~1.img"
if errorlevel 1 (echo [ERROR] Failed to flash %~1 & exit /b 1)
exit /b 0

:fail
echo.
echo ****************************************************************
echo   FLASH FAILED - do NOT reboot the phone if it is mid-flash.
echo   Fix the problem above and run this script again.
echo ****************************************************************
pause
endlocal
exit /b 1

:end
pause
endlocal
exit /b 0
