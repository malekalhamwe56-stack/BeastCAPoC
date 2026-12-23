# Beast CA proof of concept

A minimal iPhone app that draws test patterns on VITURE Beast XR glasses connected by USB-C and passes them through a Metal shader that moves the red and blue channels independently. It exists to answer one question: can an iPhone show real-time, per-pixel RGB correction on the Beast?

**Status: not yet tested on a real iPhone or real glasses, and not yet compiled.** This was written without a Mac. The shader maths was tested on a CPU (see Verification). Whether the proof of concept works depends on the on-device test below.

## Browser and calibration (not yet tried on a device)

- **Corrected browser:** the page is snapshotted and drawn through the shader. Good for reading; video does not play smoothly and may show black.
- **Direct browser:** the web view itself on the glasses, smooth, without correction.
- Clicks, scrolling and typing are sent with JavaScript, so content inside frames from other sites does not respond.
- **Desktop on the glasses:** home screen, toolbar (back, forward, reload, home, keyboard, cinema) and a pointer. The phone is the trackpad and keyboard.
- **Video:** while a large video is on screen the web view is shown live and the video is redrawn through WebGL with the same shift. The rest of that page is uncorrected meanwhile. Cross-origin or protected video may stay uncorrected or black.
- **9-point calibration:** fits the offset and radial sliders from nine measured offsets.

## What iOS allows (checked December 2026, iOS 27)

| Question | Answer |
|---|---|
| Detect the glasses | iOS reports a connected display, its size, modes and maximum refresh rate. It does not say which brand of display it is. The glasses usually also show up as a USB audio output, which the app shows as a hint. |
| Draw our own picture full-screen on the glasses | Yes. Built with the iOS 27 SDK, the app has to register a "scene accessory" first (`registerSceneAccessory(.externalNonInteractive(...))`); on iOS 18–26 the Info.plist entry is enough. Both are in this project. |
| Keep drawing while another app is in front | No. iPhone apps can't use the GPU in the background (Apple's background-GPU entitlement only applies on iPad). When you leave this app, the glasses go back to mirroring the phone. |
| Correct other apps or the whole screen | Not possible as a live overlay. iOS 27 does let an app capture the whole screen with ScreenCaptureKit, but correcting it would need GPU work in the background, which isn't allowed. Capturing your own app's content works, but that's what this app already draws directly. Protected video (Netflix etc.) also captures as black. |
| Change what the glasses do internally | No. VITURE's Glasses SDK doesn't support iOS, and iPhone apps can't talk to arbitrary USB devices. |

So the realistic target is: **correction for content that this app draws itself** (test patterns now; later e.g. a video player, photo viewer or reader inside the app).

## Known unknowns that only the glasses can answer

1. **Is the picture 1:1?** The Beast does its own processing (3DoF anchoring, screen size, distance, ultrawide). If it rescales our picture, a 1 px correction stops being 1 px. Test with 0DoF/follow mode, full screen size, and check the Fine lines pattern.
2. **Which mode does the iPhone pick?** Reviews list 1920×1080 and 1920×1200 per eye, 60 Hz by default and 120 Hz as an option. The app reads the real values instead of assuming them.
3. **Is the fringe actually fixed in screen space?** If the colour error changes when you move your eyes or the glasses on your nose, a 2D correction can only reduce it, not remove it.
4. **Both eyes receive the same picture** in normal 2D mode, so one correction applies to both. Separate left/right correction would need side-by-side 3D mode; that's a later step.

## Build and install

You need a Mac with Xcode 27 or newer (the iOS 27 SDK), an iPhone 15 or newer that supports USB-C video (not 16e, 17e or Air), and an Apple account.

1. Open `BeastCAPoC.xcodeproj`.
2. Select the BeastCAPoC target → Signing & Capabilities → pick your Team. Change the bundle identifier from `com.example.BeastCAPoC` to something unique.
3. Plug in the iPhone, choose it as the run destination, press Run. The first time, allow the developer profile on the iPhone (Settings → General → VPN & Device Management) and turn on Developer Mode if asked.

The project uses a folder-synchronised group, so any file you add under `Sources/` is compiled automatically.

## On-device test (in this order)

Settings on the glasses: normal 2D mode (not 3D, not ultrawide), 0DoF / follow, default screen size.

1. **GPU self-test, without the glasses.** Tap "GPU self-test". All lines should say PASS. This proves the shader runs correctly on the iPhone GPU.
2. **Connect the glasses.** The top of the app should show "External display: W x H px, up to N Hz" and the glasses should show the pattern, not a mirror of the phone. ✅ Passes if: the pattern appears on the glasses and the phone keeps the controls.
3. **Check 1:1 output.** Pattern "Grid": all four outer frame lines visible. Pattern "Fine lines": the 1 px stripe blocks look even, no beating or shimmer, at the centre and in the corners. ✅ Passes if: no warning about render size and no moiré.
4. **Check that sliders are live.** Move Red horizontal to +3.00. The red bars and the red edge of the white crosses on the glasses should move right immediately. Press Reset.
5. **Calibrate.** Pattern "RGB align". Look at the centre cross and adjust Red X/Y and Blue X/Y (use the ± buttons for 0.1 px steps) until the red and blue segments line up with the green ones and the white lines have no coloured edges. If the corners still fringe outward or inward, try the Radial sliders.
6. **Compare.** Hold the "Hold here to see original" bar to flip between original and corrected. Try "Split" (left half original, right half corrected). Try White text and Black text.
7. **Compare filters.** "Whole pixel" never blurs but only moves in 1 px steps; "Bilinear" is smooth but slightly soft; "Sharp" is the default. Note which looks best to you.
8. **Timing.** With the glasses on, read "Presented rate" and "Missed refreshes" after 30 seconds. The rate should match the refresh rate shown at the top.
9. **Leave the app.** Swipe home: the glasses should go back to mirroring. Come back: correction resumes.

Then tap **Copy report** and paste it back to me, together with: did the fringes visibly shrink (centre and corners), and the final slider values.

### What counts as success

The proof of concept works if steps 2–6 pass: the corrected pattern is shown on the Beast, sliders change it live, and the fringes are visibly smaller with correction on than off. If step 3 fails (picture rescaled), correction may still help but will need to be done at the scaled resolution; that's worth knowing before building the full app.

## What can and can't be corrected with a 2D shader

- **Lateral chromatic aberration** (colours land in different places, usually growing towards the edges): this is what the shader corrects, with the X/Y offsets for a constant part and Radial for the part that grows with distance from the centre.
- **Longitudinal chromatic aberration** (colours focus at different depths, so one colour is sharp and another is blurred): a shader can't refocus light. Moving channels doesn't fix it; at best sharpening one channel can hide it a little, at a cost. It's not attempted here.
- **Eye-position dependent fringes** (changes when you look around or the glasses shift): a fixed correction is right for one eye position only.

## Verification done so far (without a Mac)

- `sh Verification/run_shader_tests.sh` compiles the actual `ChromaShader.metal` source as C++ against a small CPU stand-in for Metal and checks: exact whole-pixel shifts with every filter, X/Y sign conventions, symmetric subpixel shifts, no ringing or halos at hard edges, reversal of artificially added misalignment, centred radial correction, and the before/after modes. All pass.
- Info.plist parses; the Xcode project file parses with no dangling references.
- The app compiles with Xcode 27.1 (iOS 27 SDK) on GitHub Actions.
- **Not done:** running anything on an iPhone or the glasses.

Known trade-off: the "Sharp" filter prevents halos by clamping, which makes a 1 px line shifted by exactly half a pixel about 12% brighter in total. "Bilinear" keeps brightness exact but is softer. Step 7 decides which to keep.

## Files

```
Sources/Engine/ChromaShader.metal       the correction shader
Sources/Engine/MetalCore.swift          Metal device, pipeline, texture helper
Sources/Engine/CorrectionRenderer.swift draws a pattern through the shader each frame
Sources/Engine/TestPatterns.swift       pixel-exact patterns drawn with CoreGraphics
Sources/Engine/GPUSelfTest.swift        runs the shader on the GPU and checks pixels
Sources/Engine/FrameStats.swift         frame rate, GPU time, missed frames
Sources/Display/*                       external display scene and window
Sources/App/*                           app and phone scene, iOS 27 accessory registration
Sources/UI/*                            sliders, compare controls, diagnostics
Verification/*                          CPU tests of the shader maths
```
