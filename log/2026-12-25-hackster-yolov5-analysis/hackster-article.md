Title: Running Multiple Realtime YOLOv5 Models the Quectel Pi H1

URL Source: https://www.hackster.io/whitney-knitter/running-multiple-realtime-yolov5-models-the-quectel-pi-h1-94e5ab

Markdown Content:
## [](https://www.hackster.io/whitney-knitter/running-multiple-realtime-yolov5-models-the-quectel-pi-h1-94e5ab#things)Things used in this project

## [](https://www.hackster.io/whitney-knitter/running-multiple-realtime-yolov5-models-the-quectel-pi-h1-94e5ab#story)Story

As AI-capable edge computing SBCs continue to evolve, I'm always interested in keeping up with the market and testing out new boards. Earlier this year, Quectel released a series of Pi SBCs based on different Qualcomm processors. This series of SBCs takes advantage of the familiar Pi form factor in terms of peripherals and GPIO for developer ease of starting prototyping their designs with.

The first board in Quectel's SBC Pi series is the H1 Pi board, based on Qualcomm's QCS6490 platform.

There is quite a bit of power packed into the QCS6490 processor with high-performance 64-bit octa-core processor, Adreno 643 GPU, and Hexagon Tensor Accelerator NPU with Hexagon V66 DSPs capable of up to 12 dense TOPS.

The H1 Pi is a very full-featured development board with built-in wifi, bluetooth, Ethernet, PCIe, 40-pin GPIO header, multiple video input/output and audio port.

In order to get an idea of how much this SBC can do, I knew I wanted to try running multiple ML models on it. However with the Quectel/Qualcomm software stack being completely new to me I was also curious to see how fast I would get a custom image built from the Yocto project. Thankfully the H1 Pi comes with a good [user guide](https://docs.quectel.com/en/Quectel%20Pi/Quectel%20Pi%20H1/User%20guide/User%20guide.html) which helped get me going pretty quick.

### Test Default Debian

With any new hardware out of the box, I like to test it using prebuilt images as a sanity check that the hardware isn't damaged. While the likelihood is low that hardware that gets shipped out is faulty since vendors like Quectel integrate quality control checks into their manufacturing process, you only have to get burned once chasing what you think is a bug in your Yocto configuration, but actually turns out to be bad hardware.

Quectel provides a prebuilt Debian image to give users a quick access starting point to start development on the H1 Pi board. These images can be found on the Quectel downloads page [here](https://developer.quectel.com/en/resource-download?cid=5):

I was able to follow the instructions in the H1 documentation easily to flash the prebuilt image using the standalone QDL Qualcomm programming tool, the only part that I found wasn't explicitly stated was how the QDL programmer needed to be extracted into the same directory with all of the programming files for the H1 board. I tried passing the file locations to the QDL tool when I was running it, but it baulked at something every time so just extracting it into the image directory was the path of least resistance.

Since I'm using a Linux host, I did have to disable **ModemManager** anytime I went to flash my H1 Pi. This is because when the H1 Pi is in USB mode to be programmed, it will be recognized as a **Qualcomm** modem and ModemManager will attempt to configure it.

`~$ sudo systemctl stop ModemManager`
Then after putting the H1 Pi board in USB mode by holding the USB_BOOT button when powering it on, simply run the QDL programmer passing it relevant programming files:

`~/Quectel_Pi_H1_WF_Debian_RD1_A04006$ ./qdl --storage ufs prog_firehose_Qcm6490_ddr.elf rawprogram*.xml patch*.xml`
Programming takes a few minutes, but it's not terribly long. I was then able to boot up my H1 Pi and validate my hardware was working with my monitors, mouse, keyboard, and USB webcam.

### Quectel Yocto Project Setup

While the prebuilt Debian image is good for getting up and started quickly, I personally prefer to run a fresh build of a Linux image to start development with and just use prebuilt images as a sanity check that my hardware is good. Quectel provides a well-structured Yocto project for the H1 Pi board that builds in all the needed drivers for the Qualcomm AI Runtime (QAIRT) and Qualcom AI Engine Direct (QNN) backend for interfacing with the Neural Processing Unit (NPU) of the QCS6490 processor.

The repository for the Quectel Yocto project includes a prebuilt docker container to run your build environment in as well as a script to take care of installing the necessary dependencies on the host PC.

Clone the Quectel Yocto project for the H1 Pi board:

`~$ git clone https://github.com/Quectel-Pi/Pi-H1-Linux-SDK.git~$ cd ./Pi-H1-Linux-SDK/`
This Yocto project is built on the Scarthgap version of Poky and is quite large due to the fact that it's equipped to build three different OS image types: Ubuntu, Debian, and Yocto Linux.

Quectel recommends having at least 300GB of available disk space on the host PC. I can validate that as I'm sitting at about 310GB of utilized disk space on my PC after running a few builds of both the Ubuntu and Debian images.

Install the Yocto project's dependencies (this only needs to be done once per PC/container):

`~/Pi-H1-Linux-SDK$ ./install_build_env.sh`
Source the Yocto build tools to the environment:

`~/Pi-H1-Linux-SDK$ source quectel_build/compile/build.sh`
Something that's a bit different about the Quectel Yocto project compared to other Yocto projects I've personally used is that this **build.sh** script needs to be resourced to the environment before any changes made in the Yocto project are detected and incorporated into the next build run compared to usually just sourcing it once every time the project is open.

### Enable Serial Terminal in Yocto Project

By default, the serial console is not enabled in the standard/optimized image builds for any of the images, so the output from the serial terminal on the header pins goes quiet after the UEFI completes and hands things off to the kernel during the boot process. This means the only way to log into the board is by connecting a monitor, mouse, and keyboard. There are a couple different ways to build an image with the serial console enabled:

1 - Use the DBG argument to call the bitbake that builds a debug image that keeps symbols.

`~/Pi-H1-Linux-SDK/build-qcom-wayland$ buildconfig QSM565DWF <build name> <UBUNTU|DEBIAN|LINUX> DBG`
2 - Add the serial console to the standard/optimized build (uses the STD argument).

In **./Pi-H1-Linux-SDK/layers/meta-qcom-distro/conf/local.conf** add the following line:

`SERIAL_CONSOLES = "115200;ttyMSM0"`
Then run a build for the standard image:

`~/Pi-H1-Linux-SDK/build-qcom-wayland$ buildconfig QSM565DWF <build name> <UBUNTU|DEBIAN|LINUX> STD`
I personally always like having the serial console available, but I don't always want the full debug build so I went with the latter option.

### HDMI Kernel Troubleshooting

The micro-HDMI video output on the Quectel H1 supports up to 4K @ 30 fps, and my monitors are Dell U2520Ds that go up to 1440p. However, when I initially booted up my H1 Pi board with my fresh Ubuntu image I built, I got nothing but a black screen.

When I checked the kernel log from the boot sequence, I didn't see any errors. So as far as the QCS6490 processor was concerned, it was successfully running the DSI link at 2560x1440@60. Since the prebuilt Debian image I got from the Quectel downloads page worked with my monitors, I knew the HDMI PHY hardware itself was functional so it had to be that difference in the kernel drivers causing the issue.

The simplest incompatibility it could be is a link speed issue, which is simple to test by manually changing the resolution output to something lower until you either get an output on the monitor or you are at the lowest possible resolution setting.

I manually lowered the resolution setting the H1 Pi was outputting by creating a new monitor config file (monitor.xml) for 1080p resolution, uploaded it to the H1 Pi using **scp**, placed the new config file in **/etc/xdg**, and restarted gdm (GNOME display manager) to apply the new settings.

The monitor config file (monitor.xml):

`<monitors version="2">    <configuration>        <layoutmode>physical</layoutmode>        <logicalmonitor>            <x>0</x>            <y>0</y>            <scale>1</scale>            <primary>yes</primary>            <monitor>                <monitorspec>                    <connector>HDMI-1</connector>                    <vendor>DEL</vendor>                    <product>DELL U2520D</product>                    <serial>xxxxxxx</serial>                </monitorspec>                <mode>                    <width>1920</width>                    <height>1080</height>                    <rate>60.000</rate>                </mode>            </monitor>        </logicalmonitor>    </configuration></monitors>`
Transfer to H1 Pi board using **scp** (since I had enabled the serial console, I was able to connect my H1 Pi to my wifi):

`~$ scp monitor.xml quectelpi@192.168.1.xxx:/home/quectelpi`
Move the file to **/etc/xdg**:

`quectelpi:~$ sudo mv monitor.xml /etc/xdg`
Then restart gdm:

`quectelpi:~$ sudo systemctl restart gdm`
Once I confirmed that a 1080p resolution output worked, I didn't want to have to do this for every fresh Ubuntu image so I decided to modify the Yocto project to build a solution for this into the Ubuntu image directly.

My quick fix was to just comment out the 1440p resolution option in the local copy of the mainline UXC kernel driver in **./Pi-H1-Linux-SDK/sources/quectel-src/kernel/qcom-6.6/drivers/gpu/drm/bridge/lontium-lt9611uxc.c**:

`static struct lt9611uxc_mode lt9611uxc_modes[] = {     {3840, 4400, 2160, 2250, 30},    //{2560, 2720, 1440, 1481, 60},    {1920, 2200, 1080, 1125, 60},    {1920, 2200, 1080, 1125, 30},    {1920, 2460, 1080, 1125, 25},    {1366, 1792, 768, 798, 60},    {1360, 1792, 768, 795, 60},    {1280, 1688, 1024, 1066, 60},    {1280, 1680, 800, 831, 60},    {1280, 1650, 720, 750, 60},    {1280, 1980, 720, 750, 50},    {1280, 3300, 720, 750, 30},    {1152, 1600, 864, 900, 60},    {1024, 1344, 768, 806, 60},    {800, 1056, 600, 628, 60},    {720, 864, 576, 625, 50},    {720, 858, 480, 525, 60},    {640, 800, 480, 525, 60}, };`
This way when the Ubuntu image is auto-negotiating with my monitor at boot up, it starts with the 1080p options, and I am able to successfully boot into the Ubuntu desktop with my monitors.

Interestingly enough though, after building an Ubuntu image with this patch and testing it, I built a Debian image and it ended up having the same blank screen issue as the Ubuntu image did. This is despite the fact that the prebuilt Debian image had no issues outputting an HDMI signal to my monitor, so the freshly built Debian image suddenly having this issue really threw me off.

Looking back through the boot log, I found a race condition with the kernel driver for the LT9611UX MIPI DSI/CSI to HDMI 2.0 bridge chip the QCS6490 processor uses to output to the micro-HDMI port on the H1 Pi board.

The following error printed during the boot log was the clue:

`failed to acquire enable gpio, error -16, "busy"`
There are 2 versions of the LT9611UX chip: the LT9611UXC and LT9611UXD, the latter of which just being the next generation version capable of faster link speeds. Starting in 2026, the mainline Linux kernel added driver support for the LT9611UXD which is the kernel module that tries to boot. It holds the GPIO lines for a LT9611UXD chip asking it to identify itself.

In the case of the H1 Pi board, when the chip doesn't respond because it's the LT9611UXC version, the LT9611UXD kernel module should timeout, release the GPIO lines to the the LT9611UX chip, and allow the LT9611UXC kernel module to try. But it didn't appear that the LT9611UXD kernel module was ever releasing the GPIO lines, so the LT9611UXC could never get a response from the chip either to start driving a signal to it. Since the prebuilt version of Debian was from November of 2024 and this new kernel module wasn't introduced until 2026, that's why I didn't see this issue with the prebuilt Debian image.

Weirdly enough, when I checked the Ubuntu boot log, the LT9611UXC kernel module was always coming up first before the LT9611UXD module which was why I wasn't hitting this error condition with the Ubuntu image. I ultimately decided it wasn't worth tracking down why the boot order was different because the LT9611UXD needed a patch regardless to make it release the GPIO lines to the LT9611UX chip when it exits on an error condition.

The patch for **lontium-lt9611uxd.c** was a simple two lines added to the error exit condition that starts at line 1669 of **Pi-H1-Linux-SDK/sources/quectel-src/kernel/qcom-6.6/drivers/gpu/drm/bridge/lontium-lt9611uxd.c**:

`if (!IS_ERR_OR_NULL(lt9611uxd->enable_gpio))    devm_gpiod_put(dev, lt9611uxd->enable_gpio);`
I also didn't think it was worth tracking down when couldn't find the specific version of **/drivers/gpu/drm/bridge/lontium-lt9611uxd.c** that's in the Quectel Yocto project in any of the branches or tags of the mainline Linux kernel from Linus Torvalds' repository. So it seems like it's already patched there, but I didn't want to take the risk of introducing more unknowns by simply replacing my local copy of **lontium-lt9611uxd.c** with the mainline's **lontium-lt9611ux.c** that's optimized for even more variants of the LT9611 chip.

After slogging through all of this kernel troubleshooting, I was curious why the prebuilt Debian image didn't have any issues with my monitors. When I looked at the older version of the LT9611UXC kernel module (**lontium-lt9611uxc.c**) it was using, 1440p (2560x1440@60) wasn't an option.

This older version of the kernel skipped from 1080p to 4k:

`static struct lt9611uxc_mode lt9611uxc_modes[] = {     {3840, 4400, 2160, 2250, 30},    {1920, 2200, 1080, 1125, 60},    {1920, 2200, 1080, 1125, 30},    {1920, 2460, 1080, 1125, 25},    {1366, 1792, 768, 798, 60},    {1360, 1792, 768, 795, 60},    {1280, 1688, 1024, 1066, 60},    {1280, 1680, 800, 831, 60},    {1280, 1650, 720, 750, 60},    {1280, 1980, 720, 750, 50},    {1280, 3300, 720, 750, 30},    {1152, 1600, 864, 900, 60},    {1024, 1344, 768, 806, 60},    {800, 1056, 600, 628, 60},    {720, 864, 576, 625, 50},    {720, 858, 480, 525, 60},    {640, 800, 480, 525, 60}, };`
So it was the perfect storm of the kernel module for the LT9611UXD chip not being in the prebuilt image and the old LT9611UXC kernel module not supporting 1440p as to why I didn't have any issues with it.

I don't have any 4k monitors to test my boards with, but I have to imagine there is something odd with the timing of the 1440p resolution configuration that caused it not to work which was why that resolution wasn't available in the older kernels. Otherwise, the bandwidth and lane rate of 1440p is well within the H1 Pi's hardware capabilities.

### Disable Auto Suspend Default in Yocto Project

While troubleshooting the HDMI kernel, I ended up wasting a couple hours chasing a red herring when the system ended up in this weird state after I walked away for 5 minutes to make a new pot of coffee and the Debian system went into the automatic suspend state.

Ultimately, a simple reboot was all it took to get out of that unknown state but it made me mad enough that I decided to modify the Yocto project to have the automatic suspend option disabled by default. I'm not currently running my H1 Pi on battery power so I have no need for the power consumption saving measure.

In **Pi-H1-Linux-SDK/layers/meta-quectel/recipes-products/images/qcom-multimedia-image.bbappend**, add the following lines to mask the suspend option via **systemctl**. This is the same thing as opening the settings application in the desktop image and under the **Power** tab changing the **Power Button Behavior** to **Nothing**:

`for t in sleep suspend hibernate hybrid-sleep suspend-then-hibernate; do    ln -sf /dev/null "${IMAGE_ROOTFS}/etc/systemd/system/${t}.target"done`
### Critical DSP Firmware Compatibility Bug in Yocto Project

When I initially tested my fresh image builds, I got all the way though installing Edge Impulse, gathering image data from a web camera, and doing live classification with the model with it running in Edge Impulse studio. But when I went to run the model locally on the QCS6490 processor, the DSPs in the NPU (neural processing unit) refused to start up to host the model with the following error code:

`0x80000600: apps_dev_init (failed)`
This happened both with the Debian and Ubuntu images I built from the same Yocto project when I tried running my ML model from Edge Impulse locally. While the DSPs were throwing the error code above, the Edge Impulse drivers were reporting a failure to classify error since the DSPs never came up to run the model:

`Classifying failed, error code was -3`
So I flashed the prebuilt Debian image back onto my H1 Pi to do some baseline testing. The prebuilt Debian image has some prebuilt AI applications I downloaded and ran (specifically the [Face Transformation application](https://docs.quectel.com/en/Quectel%20Pi/Quectel%20Pi%20H1/Application%20development/Open-source%20projects/Face%20transformation/Face%20transformation.html)) to validate that my hardware on my H1 Pi was ok. These prebuilt applications worked on the prebuilt image, but again the DSPs refused to start up when running them on my fresh Debian and Ubuntu images. So this meant something was wrong with either the DSP firmware in my Yocto builds.

1 / 2

Next, I cloned a new copy of the Yocto project and built a fresh Debian image with no changes to the Yocto project to rule out that any of my changes to the HDMI kernel, enabling the serial console, or disabling automatic suspend had somehow messed something up with the DSP firmware. But the DSPs still refused to start with any of the prebuilt applications from the H1 Pi's documentation [here](https://docs.quectel.com/en/Quectel%20Pi/Quectel%20Pi%20H1/Application%20development/Open-source%20projects/Open-source%20projects.html).

Since the prebuilt applications from Quectel's official documentation weren't working, that told me the issue wasn't with anything to do with the Edge Impulse drivers. This put me at a loss because whatever the incompatibility was, it was coming from the way the Yocto project was building the images.

I decided to start my troubleshooting looking at the firmware, libraries, and kernel drivers for the CDSPs themselves (the DSPs in the NPU of the QCS6490 processor) as a way to basically start at the bottom and work my way up the software stack to figure out where the failure to start the DSPs was coming from. I enlisted the help of my Claude extension in vs code to help me parse through all of the files and kernel modules.

I felt kind of silly because while I had it running automated tests swapping out different versions of the DSP firmware, libraries, and kernel modules to find what the differences were in the versions that worked vs didn't work, Claude found that the issue was from a version mismatch between the firmware that was running on the CDSPs themselves and the DSP firmwares interfacing with them in my fresh Debian/Ubuntu images. This explained why all my automated tests with different versions worked because I had matching versions between the CDSP firmwares. I never checked that the fresh image was starting with matching revision numbers between everything. (Thanks Claude for reminding me to check the simple stuff first).

Since this clean build had the mismatch, that meant the Yocto project was pulling mismatched versions of the CDSP firmwares from somewhere. The 0x80000600 error code was stemming from the DSP rejecting the unsigned shell from the mismatched version of firmware the Debian/Ubuntu OS was trying to load onto it when running a ML model.

To clarify what's happening here: the CDSPs (aka Hexagon Cores/DSP) have their own RTOS they run that the main Linux kernel remoteproc loads onto them at boot up. Then when the Linux OS needs to pass data back and forth for them to process, it loads the corresponding Hexagon program firmware from **/usr/lib/dsp** onto the CDSPs for whatever data processing operation it wants the CDSP to perform.

So there are two firmwares for the CDSPs:

1) The RTOS that is the CDSP's operating system that is loaded onto them from the mainline Linux kernel at boot from **/usr/lib/firmware/updates/qcom/qcs6490/**

2) The Hexagon application programs loaded by the Linux OS at runtime depending on the function it needs the CDSP to perform. This firmware lives in **/usr/lib/dsp**.

Inspecting the Yocto project, there is version of the CDSP firmwares in a zip file titled **QCM6490_dspso.zip** located in **Pi-H1-Linux-SDK/quectel_build/prebuilt_bpfw**. Then the bitbake recipe pulls another version from [softwarecenter.qualcomm.com](http://softwarecenter.qualcomm.com/) in **Pi-H1-Linux-SDK/layers/meta-qcom-hwe/recipes-firmware/firmware/firmware-qcm6490.inc** titled **QCM6490_fw.zip**.

The **QCM6490_dspso.zip** only contains the Hexagon application programs that go in **/usr/lib/dsp,** while **QCM6490_fw.zip** contained both the CDSP's RTOS that goes in **/usr/lib/firmware/updates/qcom/qcs6490/** and the Hexagon application programs go in **/usr/lib/dsp.** And the Hexagon application programs in **QCM6490_dspso.zip** are built against a different version of the CDSP's RTOS than what's in **QCM6490_fw.zip**.

It appears that something gets lost in the chaos between bitbake and bitbake append files of the Quectel H1 Yocto project, resulting in the image it builds pulling the Hexagon application programs from **QCM6490_dspso.zip** and the CDSP's RTOS from **QCM6490_fw.zip**. So that mismatch of Hexagon application programs being loaded into a different version of the CDSP's RTOS than what they were built against is why the DSPs were rejecting them and refusing to start.

Modifying the **hexagon-dsp-binaries_%.bbappend** to pull everything from **QCM6490_fw.zip** ensured all future Debain/Ubuntu/Linux images built had matching CDSP firmware versions.

### Build the Desired Linux Image

The Yocto project for the H1 Pi board is capable of building 3 different Linux images:

*   Yocto Linux qcom-wayland that's build entirely from source via bitbake recipes.
*   Debian 13 Trixie that downloads and integrates a prebuilt GNOME desktop root filesystem.
*   Ubuntu 26.04 that downloads and integrates a prebuilt GNOME desktop root filesystem.

After making any desired changes to the Yocto project and sourcing the Yocto build tools to the environment with the following command:

`~/Pi-H1-Linux-SDK$ source quectel_build/compile/build.sh`
The next step is to set the build target and set the name for the output image:

`buildconfig <build target> <output image name> <UBUNTU|DEBIAN|LINUX> <STD|DBG>`
The build target is the QCS6490 processor, **QSM565DWF**, then the output image name is whatever you want. I personally like to include the OS type and a unique build ID in the name of each image. The third argument is the desired OS type and the last argument is a standard build vs debug symbols included build.

For example to configure the build for the Ubuntu image:

`~/Pi-H1-Linux-SDK/build-qcom-wayland$ buildconfig QSM565DWF UbuntuPiH1_buildID UBUNTU STD`
To configure the build for the Debian image:

`~/Pi-H1-Linux-SDK/build-qcom-wayland$ buildconfig QSM565DWF DebianPiH1_buildID DEBIAN STD`
To configure the build for the Yocto Linux image (I personally did not test a build of the Yocto Linux image for my applications):

`~/Pi-H1-Linux-SDK/build-qcom-wayland$ buildconfig QSM565DWF LinuxPiH1_buildID LINUX STD`
Then finally run the build for the image:

`~/Pi-H1-Linux-SDK/build-qcom-wayland$ buildall && buildpackage`
The first time this is run will take quite a while. My computer is getting kind of old (I'm not ready to sell a kidney to buy new RAM or SSDs yet) so I let my first run go overnight. All of the subsequent builds I've run with my minor tweaks have been under 30 minutes.

### Connect to Serial Console

One of the tools that every firmware engineer should have on hand is a [USB to TTL Serial Cable](https://www.adafruit.com/product/954?srsltid=AY6E963XS9kTSW5oRZAcKISHg4CjyiqOrSyJ5c3FzR4z1Dbgq4XooPNv). It's fairly common for a lot of development boards to just have the serial interface broken out to a header pin on the board to make them easy to access without constraining users to a specific connector type.

The H1 Pi is one of those development boards. There is a 6-pin male header that the three outer pins host the serial UART ground, transmit, and receive signals.

The three pins on the edge of the board labeled GND, TXD, and RXD respectively. Connect the serial cable TX to RX as follows:

*   H1 Pi RXD pin - green TX cable pin
*   H1 Pi TXD pin - white RX cable pin
*   H1 Pi GND - black GND cable pin

Then open your serial terminal application of choice with a 115200 baud rate.

I also highly recommend enabling the session logging output to a log file. While it's easy to use grep in the command line for initial debugging, I personally need to have a log file in an editor I can search to really deep dive like I had to do with the HDMI kernel.

### Flash Image on H1 Pi

The Yocto project includes a handy script automate the flash process on the H1 Pi. The standalone programming tool can be found [here](https://docs.quectel.com/en/Quectel%20Pi/Quectel%20Pi%20H1/Operating%20system/Debian/System%20installation/System%20installation.html) though, which is what I used to flash the prebuilt Debian image onto my board as I outlined above.

As a quick note about the flashing sequence: there is a 2-pin header on the board labeled **AUTO_POWER_ON** that when it is shorted with a jumper, it tells the QSC6490 processor to go ahead and boot up as soon as a power source is connected to the USB C connector labeled **POWER_IN**. When there is no jumper on the **AUTO_POWER_ON** header, the QSC6490 processor will not boot up until the button labeled PWRKEY is pressed.

The image is flashed onto the 128GB UFS drive via USB (the USB C connector labeled USB&DP) and the QSC6490 processor must boot up in a programming mode to accommodate this. In order to enter this programming mode, the button labeled **USB_BOOT** must be held when the H1 Pi board is powered on.

I personally found that removing the jumper from the **AUTO_POWER_ON** header so I could hold the **USB_BOOT** button before pressing the **PWRKEY** button was easier than trying to plug/unplug the USB C power cable while holding the **USB_BOOT** button.

Again, since I'm using a Linux host, I did have to disable **ModemManager** anytime I went to flash my H1 Pi:

`~$ sudo systemctl stop ModemManager`
Then from within my Yocto project after a build is run, change directories back up into the main project folder and run the flash script in **./quectel_build/tools**:

`~/Pi-H1-Linux-SDK/build-qcom-wayland$ cd ../~/Pi-H1-Linux-SDK$ ./quectel_build/tools/flash.sh`
And you'll see the output from the QDL tool as it's flashing the H1 Pi board:

### Install Edge Impulse on H1 Pi

The Edge Impulse install is pretty straightforward on the Ubuntu and Debian images, which is why I chose them over the Yocto Linux image for my H1 Pi. Of course before installing Edge Impulse, we need to install its dependencies.

As with any fresh image, start by updating and upgrading all packages in the system:

`quectelpi:~$ sudo apt updatequectelpi:~$ sudo apt upgrade`
Download and install nvm using curl then use nvm to install Node.js:

`quectelpi:~$ curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.42.0/install.sh | bashquectelpi:~$ \. "$HOME/.nvm/nvm.sh"quectelpi:~$ nvm install 26`
Validate the install by checking that both nvm and node.js return the latest version:

`quectelpi:~$ node -v quectelpi:~$ npm -v`
Then install the Edge Impulse command line interface (I've found it's best to always install the CLI first):

`quectelpi:~$ npm install -g edge-impulse-cli`
And install the Edge Impulse Linux application/runner:

`quectelpi:~$ wget https://cdn.edgeimpulse.com/firmware/linux/setup-edge-impulse-qc-linux.shquectelpi:~$ bash ./setup-edge-impulse-qc-linux.sh`
One more package I found that I needed to manually install for audio data processing was **sox**:

`quectelpi:~$ sudo apt install sox`
Then in order to run the model locally with the Edge Impulse Python SDK, the PyAudo and OpenCV packages in Python3 are required:

`quectelpi:~$ sudo apt install python3-opencv python3-pyaudio`
Finally, install the Edge Impulse Python SDK itself:

`quectelpi:~$ pip3 install edge_impulse_linux`
### Add YOLOv5 Model to Edge Impulse Account

As I'll go into detail about in the next section, I ultimately chose to use the YOLOv5 real-time object detection model for my project on the H1 Pi. This particular model used to be built into Edge impulse Studio, but due to hosting issues with third party model training pipelines it was removed. It can be reimported manually into your account as a custom user block which Edge Impulse has a [git repository with a prepared copy of the model plus instructions](https://github.com/edgeimpulse/learning-block-yolov5).

First clone the model to your local machine:

`~$ git clone --recursive https://github.com/edgeimpulse/learning-block-yolov5.git~$ cd ./learning-block-yolov5/`
The initialize it as an Edge Impulse block using the CLI:

`~/learning-block-yolov5$ edge-impulse-blocks init`
And push it to your Edge Impulse Studio account (this will prompt you for your login):

`~/learning-block-yolov5$ edge-impulse-blocks push`
### Create New Edge Impulse Project

At the time of writing, the Quectel H1 Pi board is not listened explicitly as an option for a target device in Edge Impulse. But the Qualcomm Dragonwing RB3 Gen 2 Development Kit uses the exact same QCS6490 processor chip as the H1 Pi. And in Edge Impulse, as long as the target processor is the same, the specific board it's on doesn't matter. It's not depending on specific pinouts or peripherals on a development board, it just needs to be able to compile the resultant ML model for the correct target processor/architecture.

So for the target device for the project, select the **Qualcomm Dragonwing RB3 Gen 2 Development Kit**. The default parameters it fills in for the RAM, ROM, and Latency are all fine.

Then on the H1 Pi board, start the Edge Impulse service to connect it to the project in EI Studio:

`quectelpi:~$ edge-impulse-linux`
It will prompt you for your login, which project you want to connect to, and which audio/camera sources connected to the board you want to use.

The H1 Pi will then appear under the **Devices** tab once successfully connected.

### Capture Image Data

No matter how powerful of an ML model you use, it will never perform well if it's not given the right dataset to be trained on. When implementing an object detection model on image data like I'm doing here, it's important to think about what all information the model will need to correctly identify the object and how you want the model to report its classification of the target object.

Taking the my example of my dumpster fire figurine, I want the YOLO model to be able to detect it in any orientation anywhere in the frame. So I took a multiple photos of it in every orientation towards the camera, varying distances from the camera, different positions in the frame, against various different backgrounds, and in various types of lighting.

You should also consider the target model being used as to the minimum size of a dataset needed to train it. The YOLOv5 model I'm using does best with at least 100 images of a target object. In other projects where I've used the lighter weight FOMO model that's optimized for smaller embedded processors, I've found that it can work reliably with as little as 25 images in training dataset.

In terms of defining how you want the model to report its classification of the target object, there is a choice of having a single tag to indicate the object is seen, or creating multiple tags that include more information. For example with my dumpster fire figurine, I can have a single tag to identify it no matter how it's facing the camera, or I can have a tag for each orientation facing the camera (front, back, top, bottom, sides).

While you can absolutely capture your entire dataset using the camera or sensor connected to the target device, you can also upload data from other sources.

I also wanted a model to detect my cat, Moxie. So I pulled a bunch of photos of her from my camera roll so I didn't have to chase her around with my web-camera connected to my H1 Pi to get a good variety of photos.

Along with labeling the image data with bounding box tags, a certain amount of data needs to be divided out for testing the model after running interference (training) with the majority of the dataset. Edge Impulse recommends an 80/20 ratio split of your dataset between how much of the data is used for training versus model testing and even has an option to automatically split your dataset by that ratio.

### Create Impulse Using YOLOv5 Model

The next step is to create an impulse, which is the end-to-end machine learning pipeline of taking raw input data and extracting features from that data, running it through a trained model, then outputting a prediction.

The first block in the **Impulse** panel is specifying the features to extract from the data. In the case of image data, that is the resolution and size to pull from the raw image. For more capable models like YOLO, the resolution of the extracted image can be increased to increase model accuracy. However, this is another place where it's import to be aware of the capabilities of the ML model you're using. If you set the extracted image size too large here, then your model may not be able to handle it.

After the features have been extracted from the raw data, the next step is to preprocess the data send to the model, which in this case is image data which needs to be normalized and the color depth reduced:

Finally, select the ML model to use in the impulse. And returning to my earlier comment about it being import to be aware of the capabilities of the ML model let's compare the FOMO and YOLO object detection models: the FOMO's neural network is orders of magnitude smaller than the YOLO's in order to be more lightweight to fit/run on resource-constrained microcontrollers. This size difference most significantly impacts how the models extract features from the input data samples and formats its output.

The FOMO model typically downsamples an image by 8 times to then creates a heat map to determine the likelihood of where an object is located in the grid. This downsampling is critical to help prevent a context window overflow in its smaller neural network. However, if the data fed into a FOMO is still too large after the downsampling then that context window overflow occurs and the accuracy of the output object detection decreases significantly. This means that feeding a FOMO model a 1080p image resized to 320x320 results in a 40x40 grid or 1600 data points to then process and compare, which as I have learned the hard way results in terrible accuracy in deployment.

Furthermore, since the image size/resolution is constrained when using a FOMO model, that limits the amount of detail it can decipher in an image. These practical effects manifest as limiting how far away from the camera the object can be and still be detected or if your object has a lot of intricate detail that needs to be seen in order to identify it. This is referred to as a type of **overfitting.** Because the data is too large for it and model runs out of context to detect the actual target, it just ends up trying to memorize the background or noise in the image.

Now given the FOMO is a lightweight model meant for resource-constrained microcontrollers, and the H1 Pi board is equipped with the Qualcomm QCS6490 that has a built in AI engine (NPU & DSP) delivering up to 12 dense TOPS, it makes sense to utilize that performance with a beefier model like a YOLOv5 that's capable of taking in higher resolution images and picking up on finer details to more accurately detect targets. Which is exactly why I chose it to detect my dumpster fire figurine in any orientation to the camera, and my cat who is a calico with a marbled black/brown/white coat that needs the extra resolution to identify.

_Note: the YOLOv5 (added by Solomon Githu) built into EI Studio does not have the option to create an int8 model which is the only type that the QSC6490 processor can run on its CDSPs. This is why I imported the other YOLOv5 model from the git repository in a pervious step._

Now while I absolutely could have trained one YOLOv5 model to detect both my dumpster fire and my cat, I wanted to really test the performance of the QCS6490 processor to see if it could run two separate models simultaneously. This experiment came to mind after I had been working on the obstacle avoidance model for my Lego car robot and realized I was going to need multiple models to effectively cover all of the possible cases of obstacles to detect. This is because while an impulse can have multiple ML models in the pipeline, it can only have one type of input data. So in the case of my autonomous Lego car robot, I will have accelerometer data, PIR data, and image data. So I'll have at least three distinct models that will need to run simultaneously in realtime.

While I did create two separate projects, the impulse was setup exactly the same to the only difference was the image dataset.

After saving the impulse, the next step is to generate the features of the dataset. This means running the raw training data through a configured DSP block (the processing block in the Impulse tab) to extract simplified, math-friendly representations before feeding the data the neural network. For image data this is resizing the images to the specified target dimensions (320x320 in my case), converting the color depth (RGB or grayscale), and normalizing the pixel values into a clean numerical tensor to feed into the neural network of the YOLOv5 model for training.

With the data prepped for training, the next step is to train the model. The training processor simply sets which processor in the cloud device that will be used for training. While it doesn't impact how the model is itself is generated, there is some strategy to selecting one vs the other. A smaller dataset will take less time to train using the CPU, while larger datasets will need the GPU for the extra processing power.

For the number of training cycles, there is a perfect spot for every dataset. Because the model not seeing the full dataset enough time during training will make it less accurate, but if the model is trained on the same dataset too many times it will start to memorize the data as a whole and won't classify a match for the target unless it sees an image that is exactly the same as was in the training dataset. This is another version of overfitting a model.

As a note specific to the H1 Pi and its QCS6490 processor: the CDSPs need the quantized int8 format of the model to run it, so the accuracy if that version of the model is what we care about analyzing so the box to **Profile int8 model** is checked.

When training a model, you'll get a percentage accuracy score. It's represented slightly different for each model type, but it still converts to an overall percentage. For a YOLO model it is expressed as a mAP@50 score. Which stands for mean Average Precision at an IoU threshold of 0.50: an object-detection accuracy score ranging from **0 to 1** (or 0% to 100%), that counts a predicted bounding box as a match if it overlaps at least 50% with the ground-truth box, then averages that precision across all classes.

After training the model, test it with the data set aside from the overall dataset earlier. Testing data needs to be data the model hasn't seen before in training, but it still needs to be marked with the tags (bounding boxes) in order to test its accuracy post-training. You want the training accuracy and the testing accuracy to be within 5% of each other.

If there is a big delta between the training accuracy and the testing accuracy, you can click the three dots next to each data sample in the test run that failed to see what images the model was unable to identify to see what to change.

For example, if I only trained my model with photos of my cat's face or only the front side of my dumpster fire figurine then tested the models with images of Moxie facing away from the camera or a different side of the dumpster fire figurine, it'd mostly likely not detect them in the image.

Now while I've described cases where overfitting of a dataset can happen with a model, it can be very tricky to identify when it's happening because one of the signs that it's happening is counter intuitive: A classic sign of overfitting is when the model has a high accuracy in training, but when the model is tested it has terrible accuracy. Or the model has a very high accuracy in training and testing, but when it sees live (completely new) samples or is deployed on the target hardware, the accuracy decreases significantly or is zero.

If one of the above cases is not the cause, other issue could be the learning rate is too high, meaning the size of step the optimizer takes when updating a model's weights during training is too large so the calculation in the neural network starts to bounce, oscillate, diverge, or overshoot. Lowering the learning rate shrinks the steps between updating the models weights to fine tune the accuracy of it. However, it the learning rate is too low then training will take too long, get stuck, or the clouds device will run out of memory.

### Live Test Model

Once the model has been trained and tested, it's ready to be fed live data to see how it performs (I'm trying not to overload the term "test" here because I know that gets confusing). The different between test data and live data now is that the live data isn't manually marked with the target tag ahead of being fed into the model. This is a true test of the model's accuracy.

The live classification tab in EI Studio is an easy way to test live data before actually deploying the model on the hardware. The samples captured are just saved to the training data set for you to mark then use in future training passes/testing.

### Deploy YOLOv5 Model on H1 Pi

Once confident the models are ready to go, download the model locally and run on the H1 Pi:

`quectelpi:~$ edge-impulse-linux-runner`
Unless the --clean option is used, the runner application will reconnect to the last project it or the Linux application was connected to for data capture. The runner will output the live classification output of the model to the terminal and stream the video output to an HTTP port to view:

### Qualcomm AI Runtime x Edge Impulse Compatibility

Now a quick note here if you're using the prebuilt images for the H1 Pi from the Quectel downloads page: the dependencies for Edge Impulse may no longer be compatible even if you run all of the updates.

When I tested running one of my ML modes downloaded from Edge Impulse using the prebuilt Debian image, I kept getting a segment fault whenever I tried connecting the model to the socket in the Edge Impulse runner. I was able to track this issue down to a QNN version mismatch. QNN is Qualcomm's kernel drivers for their AI runtime QAIRT.

I narrowed the issue down to the QNN kernel module by having the Edge Impulse runner write to a log file while attempting to run the model in gdb so I could then use back trace to see when the segment fault was stemming from.

On the H1 Pi, I opened 2 terminal windows and in the first one ran the model with the log output to my **/tmp** directory:

`quectelpi:~$ edge-impulse-linux-runner --model-file /tmp/ei.socket`
Then in the second terminal window, opened the model's .eim binary file with gdb:

`quectelpi:~$ gdb --args /home/user/.ei-linux-runner/models/1177284/v7-quantized-runner-linux-aarch64-qnn/model.eim /tmp/ei.socket`
And ran it to trigger the crash:

`(gdb) run`
Then I used backtrace to print the call stack to see what the function/driver was that crashed:

`(gdb) bt`
Which pointed me to the QNN kernel module (libQnnTFLiteDelegate.so):

The prebuilt Debian image from their downloads page at the time I wrote this was compiled with QNN 2.29, while Edge Impulse was compiling their models with QNN 2.47. I had Claude compare the two versions to figure out why such a seemingly minor version mismatch was causing an incompatibility so bad that the model just completely crashed at launch. Turns out the QNN delegate header struct had been modified between versions 2.29 and 2.47 so the QNN kernel module wasn't able to read in any of the model's parameters correctly to be able to launch it on hardware. So TL;DR - if Edge Impulse has any issues and you're using a prebuilt image: just build a fresh image from the Yocto project.

### Run Multiple Models on H1 Pi

Of course both models ran perfectly on the H1 Pi, but the last piece was to see how well it would work running two simultaneously in realtime.

So I wrote a Python script that uses the Edge Impulse Python SDK to kick off the transfer of each model to the CDSPs in its own thread. It then pulls frames from the one video feed to send to both models. And while the two models being able to run inference within 100ms indicates the CDSPs and NPU are handling the load easily, I wanted to also have an easy visual indicator if the CPU/GPU was getting bogged down somewhere in the process.

Instead of filling a video buffer with frames, I just had the models grab the latest frame so any new frames are just dropped while they were busy running inference. This way, if the models are taking too long to run or if the CPU/GPU is getting bogged down, I'll see the video output from the models lag and get choppy. This also helps prove the models really were being run in the NPU of the QCS640 processor.

I also added arguments to be able to pass the video device index and enable or disable the video feed (that way I could still run the script from the serial terminal and just see the classifier printout:

`quectelpi:~$ python3 multi_model.py model_a.eim model_b.eim --camera /dev/video0 --show`
The model files can either be downloaded from the Deployment tab in EI Studio, or the runner can be used to download and save them to the desired file path/name. So after downloading my two models.

`quectelpi:~$ edge-impulse-linux-runner --clean --download qpi-moxi.eimquectelpi:~$ edge-impulse-linux-runner --clean --download qpi-dumpster-fire.eim`
I then ran them both with the Python script.

`quectelpi:~$ python3 multi_model.py qpi-moxi.eim qpi-dumpster-fire.eim --camera /dev/video0 --show`
Both models majority kept inference times under 100ms with some times creeping up to 150ms, which mean the NPU in the QCS6490 was handling them easily with room to run more potentially. And the output video stream was smooth with no lag, delay, or stuttering!

Just to further validate the models were running where they should, I validated they weren't showing anymore than a 2% - 3% load on the CPU and RAM:

`quectelpi:~$ top -p $(pgrep -d, -f '\.eim')`
Overall the H1 Pi board is a super powerful edge computing development kit. I definitely want to test running more models at once and ultimately work out the sensor structure for my autonomous robot's obstacle avoidance. I think building Edge Impulse into the Linux image in the Yocto project so I don't need to manually install it every time is the immediate next step though.

Also props to Moxie to tolerating sitting in front of the webcam for testing purpose after I woke her up from her nap. To be fair though, she's usually supervising from her shoulder perch.

Read more
## [](https://www.hackster.io/whitney-knitter/running-multiple-realtime-yolov5-models-the-quectel-pi-h1-94e5ab#code)Code

## [](https://www.hackster.io/whitney-knitter/running-multiple-realtime-yolov5-models-the-quectel-pi-h1-94e5ab#team)Credits
