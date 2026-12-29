/**
 * This file has been taken from the circle-stdlib project:
 *	https://github.com/smuehlst/circle-stdlib
 *
 * Convenience classes that package different levels
 * of functionality of Circle applications.
 *
 * Derive the kernel class of the application from one of
 * the CStdlibApp* classes and implement at least the
 * Run () method. Extend the Initalize () and Cleanup ()
 * methods if necessary.
 */
#ifndef _circle_stdlib_app_h
#define _circle_stdlib_app_h

#include "bootmark.h"
#include "bootmode.h"
#include "ramcard.h"
#include "screenconsole.h"
#include <circle/actled.h>
#include <circle/string.h>
#include <circle/koptions.h>
#include <circle/devicenameservice.h>
#include <circle/nulldevice.h>
#include <circle/exceptionhandler.h>
#include <circle/interrupt.h>
#include <circle/serial.h>
#include <circle/timer.h>
#include <circle/logger.h>
#include <SDCard/emmc.h>
#include <circle/input/console.h>
#include <circle/sched/scheduler.h>
#include <circle/net/netsubsystem.h>
#include <wlan/bcm4343.h>
#include <wlan/hostap/wpa_supplicant/wpasupplicant.h>

#include <circle_glue.h>
#include <fatfs/ff.h>
#include <string.h>

/**
 * Basic Circle Stdlib application that supports GPIO access.
 */
class CStdlibApp
{
public:
        CStdlibApp (const char *kernel) :
                FromKernel (kernel)
        {
        }

        virtual ~CStdlibApp (void)
        {
        }

        virtual bool Initialize (void)
        {
                return mInterrupt.Initialize ();
        }

        virtual void Run (void) = 0;

        const char *GetKernelName(void) const
        {
                return FromKernel;
        }

protected:
        CActLED            mActLED;
        CKernelOptions     mOptions;
        CDeviceNameService mDeviceNameService;
        CNullDevice        mNullDevice;
        CExceptionHandler  mExceptionHandler;
        CInterruptSystem   mInterrupt;

private:
        char const *FromKernel;
};

/**
 * Stdlib application that adds screen support
 * to the basic CStdlibApp features.
 */
class CStdlibAppScreen : public CStdlibApp
{
public:
        CStdlibAppScreen(const char *kernel)
                : CStdlibApp (kernel),
                  mpSerial (0),
                  mTimer (&mInterrupt),
                  mLogger (mOptions.GetLogLevel (), &mTimer)
        {
        }

        virtual bool Initialize (void)
        {
                if (!CStdlibApp::Initialize ())
                {
                        return false;
                }

                // The HDMI console (screenconsole.h) starts later, once the
                // settings are read (screen.enabled); it keeps the log's
                // lines until then.

                // Serial debug logging: only when requested with "logdev=ttyS1"
                // in cmdline.txt, because the same UART (GPIO14/15) is otherwise
                // used for serial MIDI. Serial MIDI is disabled in this case.
                if (strcmp (mOptions.GetLogDevice (), "ttyS1") == 0)
                {
                        mpSerial = new CSerialDevice (&mInterrupt);
                        if (!mpSerial->Initialize (115200))
                        {
                                delete mpSerial;
                                mpSerial = 0;
                        }
                }
                CDevice *pTarget =
                        mDeviceNameService.GetDevice (mOptions.GetLogDevice (), false);
                if (pTarget == 0)
                {
                        pTarget = &mNullDevice;      // (the screen takes the lines below)
                }

                if (!mLogger.Initialize (pTarget))
                {
                        return false;
                }
                mScreen.AttachLogger (&mLogger);
                BootMark ("logger");

                bool bOK = mTimer.Initialize ();
                BootMark ("timer");
                return bOK;
        }

protected:
        CScreenConsole  mScreen;        // the HDMI console (notes/hdmi.md)
        CSerialDevice   *mpSerial;      // only set when logging to ttyS1
        CTimer          mTimer;
        CLogger         mLogger;
};

/**
 * Stdlib application that adds stdio support
 * to the CStdlibAppScreen functionality.
 */
class CStdlibAppStdio: public CStdlibAppScreen
{
public:
        CStdlibAppStdio (const char *kernel)
                : CStdlibAppScreen (kernel),
                  mEMMC (&mInterrupt, &mTimer),      // (without the green LED: CBoardLED's)
#if !defined(__aarch64__) || !defined(LEAVE_QEMU_ON_HALT)
                  //mConsole (&mScreen, TRUE)
                  mConsole (&mNullDevice, &mScreen)
#else
                  mConsole (&mScreen)
#endif
        {
        }

        virtual bool Initialize (void)
        {
                if (!CStdlibAppScreen::Initialize ())
                {
                        return false;
                }

                // MiniDexed: the card's high speed (50 MHz), if cmdline.txt
                // has sdfast=1 (circle-emmc-highspeed.diff; off by default:
                // a card that misbehaves is fixed by taking it out on a PC)
                CEMMCDevice::SetHighSpeed (mOptions.GetAppOptionDecimal ("sdfast", 0) == 1);
                if (!mEMMC.Initialize ())
                {
                        return false;
                }
                BootMark ("sd card");

                if (f_mount (&mFileSystem, "SD:", 1) != FR_OK)
                {
                        mLogger.Write (GetKernelName (), LogError, "Cannot mount the SD card");

                        return false;
                }

                // A sync that the power cut is finished (support/ramcard.h), before any
                // file is read: whatever boot.mode is, for the card is half written
                CEMMCDevice::SetReadOnly (FALSE);
                const CRAMCard::TFinish Sync = CRAMCard::Finish ();
                if (Sync != CRAMCard::NoSync)
                {
                        mLogger.Write (GetKernelName (), Sync == CRAMCard::Finished ? LogNotice : LogWarning,
                                       "A sync to the SD card was cut: %s", Sync == CRAMCard::Finished
                                       ? "finished" : "it could not be finished, so the card is read-only");
                        (void) f_mount (&mFileSystem, "SD:", 1);        // (it was mounted a moment ago)
                }
                CEMMCDevice::SetReadOnly (CBootMode::IsLocked ());

                BootMark ("mount");
                CConsole *pConsole = &mConsole;
                if (mpSerial != 0)
                {
                        // Serial debug logging is active: send stdout
                        // (printf, std::cout) to the serial port as well
                        pConsole = new CConsole (&mNullDevice, mpSerial);
                }

                if (!pConsole->Initialize ())
                {
                        return false;
                }

                // Initialize newlib stdio with a reference to Circle's console
                // (Remove mFileSystem as a parameter to mirror change in circle-stdlib's
                //  commit "Remove obsolete FATFS-related code", dated Dec 2022)
                CGlueStdioInit (*pConsole);

                mLogger.Write (GetKernelName (), LogNotice, "Compile time: " __DATE__ " " __TIME__);

                return true;
        }
		
protected:
        CEMMCDevice     mEMMC;
        FATFS           mFileSystem;
        CConsole        mConsole;
};

#endif
