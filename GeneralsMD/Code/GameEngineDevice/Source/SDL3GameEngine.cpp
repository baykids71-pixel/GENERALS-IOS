/*
**	Command & Conquer Generals Zero Hour(tm)
**	Copyright 2025 Electronic Arts Inc.
**
**	This program is free software: you can redistribute it and/or modify
**	it under the terms of the GNU General Public License as published by
**	the Free Software Foundation, either version 3 of the License, or
**	(at your option) any later version.
**
**	This program is distributed in the hope that it will be useful,
**	but WITHOUT ANY WARRANTY; without even the implied warranty of
**	MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
**	GNU General Public License for more details.
**
**	You should have received a copy of the GNU General Public License
**	along with this program.  If not, see <http://www.gnu.org/licenses/>.
*/

/*
** SDL3GameEngine.cpp
**
** Linux implementation of GameEngine using SDL3 for windowing/input.
**
** TheSuperHackers @feature CnC_Generals_Linux 07/02/2026
** Provides SDL3-based input and window management for Linux builds.
** Based on fighter19 reference implementation.
*/

#ifndef _WIN32

#include "SDL3GameEngine.h"
#include "OpenALAudioManager.h"
#include "SDL3Device/GameClient/SDL3Mouse.h"
#include "SDL3Device/GameClient/SDL3Keyboard.h"
#include "GameClient/Mouse.h"
#include "GameClient/Keyboard.h"
#include "GameClient/GameWindow.h"
#include "GameClient/GameWindowManager.h"
#include "GameClient/Display.h"
#include "GameClient/Gadget.h"
#include "W3DDevice/GameLogic/W3DGameLogic.h"
#include "W3DDevice/GameClient/W3DGameClient.h"
#include "W3DDevice/Common/W3DModuleFactory.h"
#include "W3DDevice/Common/W3DThingFactory.h"
#include "W3DDevice/Common/W3DFunctionLexicon.h"
#include "W3DDevice/Common/W3DRadar.h"
#include "W3DDevice/GameClient/W3DParticleSys.h"
#include "W3DDevice/GameClient/W3DWebBrowser.h"
#include "StdDevice/Common/StdLocalFileSystem.h"
#include "StdDevice/Common/StdBIGFileSystem.h"
#include "Common/GlobalData.h"
#include "Common/FramePacer.h"
#include <SDL3/SDL.h>
#include <SDL3/SDL_vulkan.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cmath>
#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif

// Extern globals for input devices (set by GameClient)
extern Mouse *TheMouse;
extern Keyboard *TheKeyboard;
extern GameWindowManager *TheWindowManager;

#if defined(TARGET_OS_IPHONE) && TARGET_OS_IPHONE
#include <atomic>

// ---------------------------------------------------------------------------
// iOS app lifecycle
//
// iOS suspends the process when the app leaves the foreground. Any GPU work
// submitted around suspension stalls on drawable acquisition (MoltenVK waits
// out a timeout per present), which surfaces as multi-second input hangs right
// after resuming. SDL warns that lifecycle events can arrive outside the
// normal poll cycle, so they are captured in an event watcher that fires
// immediately on the delivering thread; the engine update loop checks the
// flag and skips simulation + rendering while backgrounded.
// ---------------------------------------------------------------------------
// Two independent reasons to halt the render/sim loop on iOS:
//  - BACKGROUNDED (home / switched away): the process is about to be suspended.
//  - INACTIVE (multitasking switcher open, Control Center, a notification
//    banner): iOS snapshots the window and owns the CAMetalLayer drawable during
//    this window — and crucially, opening the app switcher fires resign-active
//    WITHOUT a full background transition.
// Acquiring a Metal drawable during EITHER state fights iOS for the layer; across
// repeated suspend/switcher cycles MoltenVK is driven into an unrecoverable
// surface state and the app crashes (the reported "crashes after backgrounding /
// multitasking a few times"). Pause whenever either is set.
#if defined(__APPLE__)
extern "C" void* objc_autoreleasePoolPush(void);
extern "C" void objc_autoreleasePoolPop(void* context);
#endif

#if defined(TARGET_OS_IPHONE) && TARGET_OS_IPHONE
static std::atomic<bool> s_appBackgrounded{false};
static std::atomic<bool> s_appInactive{false};
static std::mutex s_renderLifecycleMutex;

// GeneralsX @bugfix msudario 10/10/2026 Exported check for dx8wrapper.cpp to skip Present/Reset when backgrounded
bool IOS_ShouldPauseRendering()
{
	return s_appBackgrounded.load(std::memory_order_relaxed) ||
	       s_appInactive.load(std::memory_order_relaxed);
}

static inline bool iosShouldPauseRendering()
{
	return IOS_ShouldPauseRendering();
}

static bool SDLCALL iosLifecycleWatcher(void *userdata, SDL_Event *event)
{
	switch (event->type) {
		case SDL_EVENT_WILL_ENTER_BACKGROUND:
		case SDL_EVENT_DID_ENTER_BACKGROUND:
			s_appBackgrounded.store(true, std::memory_order_release);
			{
				// GeneralsX @bugfix msudario 10/10/2026 Wait for in-flight frame render to complete before process suspension
				std::lock_guard<std::mutex> lock(s_renderLifecycleMutex);
			}
			break;
		case SDL_EVENT_DID_ENTER_FOREGROUND:
			s_appBackgrounded.store(false, std::memory_order_release);
			break;
		// Resign/become active. On iOS, SDL maps applicationWillResignActive ->
		// window focus lost and applicationDidBecomeActive -> window focus gained.
		// Stay paused until fully active again (focus regained), which arrives
		// after DID_ENTER_FOREGROUND.
		case SDL_EVENT_WINDOW_FOCUS_LOST:
			s_appInactive.store(true, std::memory_order_release);
			break;
		case SDL_EVENT_WINDOW_FOCUS_GAINED:
			s_appInactive.store(false, std::memory_order_release);
			break;
		default:
			break;
	}
	return true;
}
#endif

// ---------------------------------------------------------------------------
// iOS touch -> mouse gesture translation
//
// One-finger drag pans the camera. A press-and-hold followed by a drag performs
// the stock RTS drag-box selection. A stationary tap selects/issues commands;
// a stationary long press sends the contextual right-click. Two fingers are
// reserved for pinch zoom and never generate camera-pan mouse movement.
// ---------------------------------------------------------------------------
namespace {

struct TouchState {
	enum Phase {
		IDLE,
		PENDING,    // waiting to distinguish tap, camera pan, or hold
		PAN_ONE,    // one-finger camera pan (right mouse button held)
		HOLDING,    // hold threshold passed; waiting for movement or release
		SELECTING,  // long-press + drag selection (left mouse button held)
		PAN,        // two-finger pinch zoom
		SUPPRESSED, // remaining finger after a pinch ends; wait for full release
		UI,         // touch began on a game UI control; never becomes a camera gesture
		BUILDING,   // placing a building: left-drag controls its facing
		DOCK        // Mobile Action Dock consumed this touch
	};

	Phase phase = IDLE;
	SDL_FingerID finger1 = 0;
	SDL_FingerID finger2 = 0;
	float downX = 0.0f, downY = 0.0f;
	float lastX = 0.0f, lastY = 0.0f;
	float panX = 0.0f, panY = 0.0f;
	float pinchDist = 0.0f;
	float panVelocityX = 0.0f, panVelocityY = 0.0f;
	Uint64 lastPanMotionTicks = 0;
	Uint64 inertiaLastTicks = 0;
	bool inertiaActive = false;
	float pinchWheelRemainder = 0.0f;
	Uint64 downTicks = 0;
	Uint64 lastTapTicks = 0;
	float lastTapX = 0.0f, lastTapY = 0.0f;
	bool hasLastTap = false;
	float f1x = 0.0f, f1y = 0.0f, f2x = 0.0f, f2y = 0.0f;
};

TouchState s_touch;

const Uint64 LONG_PRESS_MS = 350;
const Uint64 DOUBLE_TAP_MS = 400;
const float DOUBLE_TAP_RADIUS_PX = 28.0f;
const float TOUCH_PAN_K = 1.0f;
const float PINCH_WHEEL_PER_PIXEL = 0.08f;
const float TOUCH_INERTIA_DECELERATION = 5.0f;
const float TOUCH_INERTIA_MIN_SPEED = 24.0f;

// Match the Android fork camera-drag sensitivity, using the existing Scroll Speed setting.
float iosTouchPanSensitivity()
{
	float factor = TheGlobalData ? TheGlobalData->m_keyboardScrollFactor : 0.5f;
	float sensitivity = factor * 6.0f;
	if (sensitivity < 0.5f) sensitivity = 0.5f;
	if (sensitivity > 8.0f) sensitivity = 8.0f;
	return sensitivity;
}

void panCameraByTouch(float deltaX, float deltaY)
{
	if (!TheTacticalView || !TheGameLogic || !TheGameLogic->isInGame() || TheGameLogic->isInShellGame()) {
		return;
	}
	const float sensitivity = iosTouchPanSensitivity();
	Coord2D offset;
	offset.x = -deltaX * TOUCH_PAN_K * sensitivity;
	offset.y = -deltaY * TOUCH_PAN_K * sensitivity;
	if (offset.x != 0.0f || offset.y != 0.0f) {
		TheTacticalView->userScrollBy(&offset);
	}
}

// Continue the last one-finger drag with gradually decreasing velocity.
void updateTouchPanInertia()
{
	if (!s_touch.inertiaActive) return;

	const Uint64 now = SDL_GetTicks();
	if (s_touch.inertiaLastTicks == 0) {
		s_touch.inertiaLastTicks = now;
		return;
	}
	float deltaSeconds = (float)(now - s_touch.inertiaLastTicks) * 0.001f;
	s_touch.inertiaLastTicks = now;
	if (deltaSeconds <= 0.0f) return;
	if (deltaSeconds > 0.05f) deltaSeconds = 0.05f;

	const float speed = SDL_sqrtf(s_touch.panVelocityX * s_touch.panVelocityX +
	                              s_touch.panVelocityY * s_touch.panVelocityY);
	if (speed < TOUCH_INERTIA_MIN_SPEED) {
		s_touch.inertiaActive = false;
		s_touch.panVelocityX = s_touch.panVelocityY = 0.0f;
		return;
	}

	panCameraByTouch(s_touch.panVelocityX * deltaSeconds,
	                 s_touch.panVelocityY * deltaSeconds);
	const float decay = (float)std::exp(-TOUCH_INERTIA_DECELERATION * deltaSeconds);
	s_touch.panVelocityX *= decay;
	s_touch.panVelocityY *= decay;
}
const float TAP_DEAD_ZONE_PX = 1.5f;

void sendSyntheticMouse(SDL3Mouse *mouse, SDL_Window *window, Uint32 type,
                        float x, float y, Uint8 button = 0, float wheelY = 0.0f,
                        Uint8 clicks = 1, float relX = 0.0f, float relY = 0.0f)
{
	const SDL_WindowID windowID = SDL_GetWindowID(window);
	SDL_Event ev;
	SDL_zero(ev);
	ev.type = type;
	switch (type) {
		case SDL_EVENT_MOUSE_MOTION:
			ev.motion.windowID = windowID;
			ev.motion.x = x;
			ev.motion.y = y;
			// SDL3Mouse forwards xrel/yrel to the RTS camera movement code.
			ev.motion.xrel = relX;
			ev.motion.yrel = relY;
			break;
		case SDL_EVENT_MOUSE_BUTTON_DOWN:
		case SDL_EVENT_MOUSE_BUTTON_UP:
			ev.button.windowID = windowID;
			ev.button.button = button;
			ev.button.down = (type == SDL_EVENT_MOUSE_BUTTON_DOWN);
			ev.button.clicks = clicks;
			ev.button.x = x;
			ev.button.y = y;
			break;
		case SDL_EVENT_MOUSE_WHEEL:
			ev.wheel.windowID = windowID;
			ev.wheel.x = 0.0f;
			ev.wheel.y = wheelY;
			ev.wheel.mouse_x = x;
			ev.wheel.mouse_y = y;
			break;
	}
	mouse->addSDLEvent(&ev);
}

void beginTwoFingerPan(SDL3Mouse *mouse, SDL_Window *window, int winW, int winH)
{
	s_touch.panX = (s_touch.f1x + s_touch.f2x) * 0.5f * (float)winW;
	s_touch.panY = (s_touch.f1y + s_touch.f2y) * 0.5f * (float)winH;
	const float dx = (s_touch.f1x - s_touch.f2x) * (float)winW;
	const float dy = (s_touch.f1y - s_touch.f2y) * (float)winH;
	s_touch.pinchDist = SDL_sqrtf(dx * dx + dy * dy);
	s_touch.pinchWheelRemainder = 0.0f;
	// Two-finger gesture is reserved for pinch zoom; do not start a camera-pan drag.
	s_touch.phase = TouchState::PAN;
}

bool touchStartedOverGameUI(float rawX, float rawY, SDL_Window *window)
{
	if (!TheWindowManager || !TheDisplay || !window) return false;
	int winW = 0, winH = 0;
	SDL_GetWindowSize(window, &winW, &winH);
	if (winW <= 0 || winH <= 0) return false;
	int logicalX = 0, logicalY = 0;
	int vx = 0, vy = 0, vw = 0, vh = 0;
	if (TheDisplay->getViewportRect(vx, vy, vw, vh) && vw > 0 && vh > 0) {
		int x = (int)rawX - vx;
		int y = (int)rawY - vy;
		if (x < 0) x = 0; else if (x > vw) x = vw;
		if (y < 0) y = 0; else if (y > vh) y = vh;
		logicalX = (int)(x * (float)TheDisplay->getWidth() / (float)vw);
		logicalY = (int)(y * (float)TheDisplay->getHeight() / (float)vh);
	} else {
		logicalX = (int)(rawX * (float)TheDisplay->getWidth() / (float)winW);
		logicalY = (int)(rawY * (float)TheDisplay->getHeight() / (float)winH);
	}
	// Touch coordinates can land a few logical pixels beside a narrow command
	// button after viewport scaling/rounding. Treat the immediate neighborhood as
	// UI too, so a tap on Defend or another HUD control never starts camera pan.
	const int hitSlop = 8;
	const int displayW = (int)TheDisplay->getWidth();
	const int displayH = (int)TheDisplay->getHeight();
	for (int offsetY = -hitSlop; offsetY <= hitSlop; offsetY += hitSlop) {
		for (int offsetX = -hitSlop; offsetX <= hitSlop; offsetX += hitSlop) {
			const int sampleX = logicalX + offsetX;
			const int sampleY = logicalY + offsetY;
			if (sampleX >= 0 && sampleX < displayW &&
			    sampleY >= 0 && sampleY < displayH &&
			    TheWindowManager->getWindowUnderCursor(sampleX, sampleY, FALSE) != nullptr) {
				return true;
			}
		}
	}
	return false;
}

void handleTouchEvent(SDL3Mouse *mouse, SDL_Window *window, const SDL_Event &event)
{
	int winW = 0, winH = 0;
	SDL_GetWindowSize(window, &winW, &winH);
	const float px = event.tfinger.x * (float)winW;
	const float py = event.tfinger.y * (float)winH;

	switch (event.type) {
	case SDL_EVENT_FINGER_DOWN:
		if (s_touch.phase == TouchState::IDLE) {
			// Preserve the native Mobile Action Dock, which consumes touches before map gestures.
			if (TheInGameUI && TheDisplay) {
				const int scaledX = (winW > 0) ? (int)(px * (float)TheDisplay->getWidth() / (float)winW) : (int)px;
				const int scaledY = (winH > 0) ? (int)(py * (float)TheDisplay->getHeight() / (float)winH) : (int)py;
				if (TheInGameUI->handleMobileActionDockTouch(scaledX, scaledY, true)) {
					s_touch.phase = TouchState::DOCK;
					return;
				}
			}
			s_touch.finger1 = event.tfinger.fingerID;
			if (touchStartedOverGameUI(px, py, window)) {
				s_touch.phase = TouchState::UI;
			} else if (TheMouse &&
			           (TheMouse->getMouseCursor() == Mouse::BUILD_PLACEMENT ||
			            TheMouse->getMouseCursor() == Mouse::INVALID_BUILD_PLACEMENT)) {
				// Native Generals building rotation is a left-button drag during placement.
				s_touch.phase = TouchState::BUILDING;
			} else {
				s_touch.phase = TouchState::PENDING;
			}
			s_touch.downX = s_touch.lastX = px;
			s_touch.downY = s_touch.lastY = py;
			s_touch.f1x = event.tfinger.x;
			s_touch.f1y = event.tfinger.y;
			s_touch.downTicks = SDL_GetTicks();
			s_touch.panVelocityX = s_touch.panVelocityY = 0.0f;
			s_touch.lastPanMotionTicks = s_touch.downTicks;
			s_touch.inertiaActive = false;
			sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_MOTION, px, py);
			if (s_touch.phase == TouchState::UI || s_touch.phase == TouchState::BUILDING) {
				sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_BUTTON_DOWN, px, py, SDL_BUTTON_LEFT);
			}
		}
		else if (s_touch.phase == TouchState::PENDING ||
		         s_touch.phase == TouchState::PAN_ONE ||
		         s_touch.phase == TouchState::HOLDING) {
			s_touch.finger2 = event.tfinger.fingerID;
			s_touch.f2x = event.tfinger.x;
			s_touch.f2y = event.tfinger.y;
			// One-finger camera drag uses View::userScrollBy; no synthetic mouse button is held.
			beginTwoFingerPan(mouse, window, winW, winH);
		}
		else if (s_touch.phase == TouchState::SELECTING) {
			s_touch.finger2 = event.tfinger.fingerID;
			s_touch.f2x = event.tfinger.x;
			s_touch.f2y = event.tfinger.y;
			sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_BUTTON_UP,
			                   s_touch.lastX, s_touch.lastY, SDL_BUTTON_LEFT);
			beginTwoFingerPan(mouse, window, winW, winH);
		}
		break;

	case SDL_EVENT_FINGER_MOTION: {
		const float previousX = s_touch.lastX;
		const float previousY = s_touch.lastY;
		if (event.tfinger.fingerID == s_touch.finger1) {
			s_touch.f1x = event.tfinger.x;
			s_touch.f1y = event.tfinger.y;
			s_touch.lastX = px;
			s_touch.lastY = py;
		} else if (s_touch.phase == TouchState::PAN && event.tfinger.fingerID == s_touch.finger2) {
			s_touch.f2x = event.tfinger.x;
			s_touch.f2y = event.tfinger.y;
		} else {
			break;
		}

		if (s_touch.phase == TouchState::UI && event.tfinger.fingerID == s_touch.finger1) {
			sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_MOTION, px, py);
		}
		else if (s_touch.phase == TouchState::BUILDING && event.tfinger.fingerID == s_touch.finger1) {
			// Keep left held and forward relative motion so the engine can set facing.
			sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_MOTION, px, py,
			                   0, 0.0f, 1, px - previousX, py - previousY);
		}
		else if (event.tfinger.fingerID == s_touch.finger1 &&
		    (s_touch.phase == TouchState::PENDING || s_touch.phase == TouchState::HOLDING)) {
			const float moved = SDL_fabsf(px - s_touch.downX) + SDL_fabsf(py - s_touch.downY);
			if (moved >= TAP_DEAD_ZONE_PX) {
				s_touch.hasLastTap = false;
				if (s_touch.phase == TouchState::HOLDING) {
					// Long-press followed by movement becomes a PC-style selection box.
					sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_MOTION, s_touch.downX, s_touch.downY);
					sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_BUTTON_DOWN,
					                   s_touch.downX, s_touch.downY, SDL_BUTTON_LEFT);
					sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_MOTION, px, py);
					s_touch.phase = TouchState::SELECTING;
				} else {
					// A normal one-finger drag pans the camera.
					// Match the Android fork drag feel: the world follows the finger via View::userScrollBy.
					panCameraByTouch(px - previousX, py - previousY);
					s_touch.phase = TouchState::PAN_ONE;
					s_touch.lastPanMotionTicks = SDL_GetTicks();
				}
			}
		}
		else if (s_touch.phase == TouchState::PAN_ONE && event.tfinger.fingerID == s_touch.finger1) {
			const Uint64 now = SDL_GetTicks();
			const Uint64 elapsed = now - s_touch.lastPanMotionTicks;
			const float deltaX = px - previousX;
			const float deltaY = py - previousY;
			panCameraByTouch(deltaX, deltaY);
			if (elapsed > 0 && elapsed <= 100) {
				const float sampleX = deltaX * 1000.0f / (float)elapsed;
				const float sampleY = deltaY * 1000.0f / (float)elapsed;
				// Smooth noisy touch samples without changing the direct drag response.
				s_touch.panVelocityX = s_touch.panVelocityX * 0.65f + sampleX * 0.35f;
				s_touch.panVelocityY = s_touch.panVelocityY * 0.65f + sampleY * 0.35f;
			}
			s_touch.lastPanMotionTicks = now;
		}
		else if (s_touch.phase == TouchState::SELECTING && event.tfinger.fingerID == s_touch.finger1) {
			sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_MOTION, px, py);
		}
		else if (s_touch.phase == TouchState::PAN) {
			// Pinch-only mode: track distance between fingers and emit zoom wheel
			// input. Finger midpoint movement must never pan the camera.
			const float cx = (s_touch.f1x + s_touch.f2x) * 0.5f * (float)winW;
			const float cy = (s_touch.f1y + s_touch.f2y) * 0.5f * (float)winH;
			const float previousPinchDist = s_touch.pinchDist;
			const float dx = (s_touch.f1x - s_touch.f2x) * (float)winW;
			const float dy = (s_touch.f1y - s_touch.f2y) * (float)winH;
			const float dist = SDL_sqrtf(dx * dx + dy * dy);
			if (previousPinchDist > 1.0f) {
				const float distanceDelta = dist - previousPinchDist;
				// Preserve sub-notch movement between touch samples. The mouse layer
				// stores wheel movement as 1/120 units, so truncating each tiny sample
				// independently would make pinch zoom feel stepped or intermittently stop.
				s_touch.pinchWheelRemainder += distanceDelta * PINCH_WHEEL_PER_PIXEL * (float)MOUSE_WHEEL_DELTA;
				const int wheelUnits = (int)s_touch.pinchWheelRemainder;
				if (wheelUnits != 0) {
					s_touch.pinchWheelRemainder -= (float)wheelUnits;
					sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_WHEEL,
					                   cx, cy, 0, (float)wheelUnits / (float)MOUSE_WHEEL_DELTA);
				}
			}
			s_touch.pinchDist = dist;
		}
		break;
	}

	case SDL_EVENT_FINGER_UP:
	case SDL_EVENT_FINGER_CANCELED:
		if (s_touch.phase == TouchState::DOCK) {
			if (TheInGameUI && TheDisplay) {
				const int scaledX = (winW > 0) ? (int)(px * (float)TheDisplay->getWidth() / (float)winW) : (int)px;
				const int scaledY = (winH > 0) ? (int)(py * (float)TheDisplay->getHeight() / (float)winH) : (int)py;
				TheInGameUI->handleMobileActionDockTouch(scaledX, scaledY, false);
			}
			s_touch.phase = TouchState::IDLE;
			return;
		}
		if (event.tfinger.fingerID != s_touch.finger1 &&
		    !(s_touch.phase == TouchState::PAN && event.tfinger.fingerID == s_touch.finger2)) {
			break;
		}
		if (s_touch.phase == TouchState::PAN && event.type == SDL_EVENT_FINGER_UP) {
			// End the pinch as a single gesture. Do not let the remaining finger
			// turn into a fresh one-finger drag or tap until it is also lifted.
			if (event.tfinger.fingerID == s_touch.finger1) {
				s_touch.finger1 = s_touch.finger2;
			}
			s_touch.phase = TouchState::SUPPRESSED;
			break;
		}
		if (s_touch.phase == TouchState::SUPPRESSED) {
			s_touch.phase = TouchState::IDLE;
			break;
		}
		if (event.type == SDL_EVENT_FINGER_CANCELED) {
			if (s_touch.phase == TouchState::UI || s_touch.phase == TouchState::BUILDING) {
				sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_BUTTON_UP, px, py, SDL_BUTTON_LEFT);
			} else if (s_touch.phase == TouchState::SELECTING) {
				sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_BUTTON_UP, px, py, SDL_BUTTON_LEFT);
			}
			s_touch.phase = TouchState::IDLE;
			break;
		}
		switch (s_touch.phase) {
			case TouchState::UI:
			case TouchState::BUILDING:
				sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_BUTTON_UP, px, py, SDL_BUTTON_LEFT);
				break;
			case TouchState::PENDING: {
				// Preserve native RTS double-click selection for same-type units.
				const Uint64 now = SDL_GetTicks();
				Uint8 clickCount = 1;
				const float tapDistance = SDL_fabsf(s_touch.downX - s_touch.lastTapX) +
				                          SDL_fabsf(s_touch.downY - s_touch.lastTapY);
				if (s_touch.hasLastTap &&
				    now - s_touch.lastTapTicks <= DOUBLE_TAP_MS &&
				    tapDistance <= DOUBLE_TAP_RADIUS_PX) {
					clickCount = 2;
					s_touch.hasLastTap = false;
				} else {
					s_touch.lastTapTicks = now;
					s_touch.lastTapX = s_touch.downX;
					s_touch.lastTapY = s_touch.downY;
					s_touch.hasLastTap = true;
				}
				sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_MOTION, s_touch.downX, s_touch.downY);
				sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_BUTTON_DOWN,
				                   s_touch.downX, s_touch.downY, SDL_BUTTON_LEFT, 0.0f, clickCount);
				sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_BUTTON_UP,
				                   s_touch.downX, s_touch.downY, SDL_BUTTON_LEFT, 0.0f, clickCount);
				break;
			}
			case TouchState::HOLDING:
				// A long press is not part of a tap/double-tap sequence.
				s_touch.hasLastTap = false;
				// Stationary long-press sends the game's contextual right-click.
				sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_MOTION, s_touch.downX, s_touch.downY);
				sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_BUTTON_DOWN,
				                   s_touch.downX, s_touch.downY, SDL_BUTTON_RIGHT);
				sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_BUTTON_UP,
				                   s_touch.downX, s_touch.downY, SDL_BUTTON_RIGHT);
				break;
			case TouchState::PAN_ONE:
				// Start momentum only for a normal finger release, never for cancellation.
				if (event.type == SDL_EVENT_FINGER_UP) {
					const float speed = SDL_sqrtf(s_touch.panVelocityX * s_touch.panVelocityX +
					                              s_touch.panVelocityY * s_touch.panVelocityY);
					s_touch.inertiaActive = speed >= TOUCH_INERTIA_MIN_SPEED;
					s_touch.inertiaLastTicks = SDL_GetTicks();
				} else {
					s_touch.inertiaActive = false;
					s_touch.panVelocityX = s_touch.panVelocityY = 0.0f;
				}
				break;
			case TouchState::SELECTING:
				sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_BUTTON_UP, px, py, SDL_BUTTON_LEFT);
				break;
			case TouchState::PAN:
				// Pinch zoom never presses a mouse button; do not inject a stray
				// right-button release that can disturb the next drag gesture.
				break;
			default:
				break;
		}
		s_touch.phase = TouchState::IDLE;
		break;
	}
}

// Release any synthetic button held by an interrupted gesture before focus/suspension.
void resetTouchState(SDL3Mouse *mouse, SDL_Window *window)
{
	if (mouse && window) {
		if (s_touch.phase == TouchState::UI || s_touch.phase == TouchState::BUILDING ||
		    s_touch.phase == TouchState::SELECTING) {
			sendSyntheticMouse(mouse, window, SDL_EVENT_MOUSE_BUTTON_UP,
			                   s_touch.lastX, s_touch.lastY, SDL_BUTTON_LEFT);
		}
	}
	s_touch = TouchState();
}

void updateTouchLongPress(SDL3Mouse *mouse, SDL_Window *window)
{
	if (s_touch.phase == TouchState::PENDING &&
	    (SDL_GetTicks() - s_touch.downTicks) >= LONG_PRESS_MS) {
		// Defer the action until release vs movement determines context:
		// release = contextual click; move = drag-box selection.
		s_touch.phase = TouchState::HOLDING;
	}
}

} // anonymous namespace
#endif // TARGET_OS_IPHONE

namespace {

Bool DecodeNextUtf8Codepoint(const char* text, size_t length, size_t& offset, UnsignedInt& outCodepoint)
{
	outCodepoint = 0;
	if (!text || offset >= length) {
		return false;
	}

	const unsigned char first = static_cast<unsigned char>(text[offset]);
	if (first == 0) {
		return false;
	}

	if (first < 0x80) {
		outCodepoint = first;
		offset += 1;
		return true;
	}

	if ((first & 0xE0) == 0xC0 && offset + 1 < length) {
		const unsigned char second = static_cast<unsigned char>(text[offset + 1]);
		if ((second & 0xC0) == 0x80) {
			outCodepoint = ((first & 0x1F) << 6) | (second & 0x3F);
			offset += 2;
			return true;
		}
	}

	if ((first & 0xF0) == 0xE0 && offset + 2 < length) {
		const unsigned char second = static_cast<unsigned char>(text[offset + 1]);
		const unsigned char third = static_cast<unsigned char>(text[offset + 2]);
		if ((second & 0xC0) == 0x80 && (third & 0xC0) == 0x80) {
			outCodepoint = ((first & 0x0F) << 12) | ((second & 0x3F) << 6) | (third & 0x3F);
			offset += 3;
			return true;
		}
	}

	if ((first & 0xF8) == 0xF0 && offset + 3 < length) {
		const unsigned char second = static_cast<unsigned char>(text[offset + 1]);
		const unsigned char third = static_cast<unsigned char>(text[offset + 2]);
		const unsigned char fourth = static_cast<unsigned char>(text[offset + 3]);
		if ((second & 0xC0) == 0x80 && (third & 0xC0) == 0x80 && (fourth & 0xC0) == 0x80) {
			outCodepoint = ((first & 0x07) << 18) | ((second & 0x3F) << 12) | ((third & 0x3F) << 6) | (fourth & 0x3F);
			offset += 4;
			return true;
		}
	}

	// Invalid UTF-8 sequence: skip one byte and keep processing.
	offset += 1;
	return false;
}

}

/**
 * Constructor: Initialize SDL3 game engine state
 */
SDL3GameEngine::SDL3GameEngine()
	: GameEngine(),
	  m_SDLWindow(nullptr),
	  m_IsInitialized(false),
	  m_IsActive(false),
	  m_IsTextInputActive(false),
	  m_TextInputFocusWindow(nullptr)
{
	fprintf(stderr, "DEBUG: SDL3GameEngine::SDL3GameEngine() created\n");
}

/**
 * Destructor: Cleanup SDL3 resources
 */
SDL3GameEngine::~SDL3GameEngine()
{
	if (m_SDLWindow && m_IsTextInputActive) {
		SDL_StopTextInput(m_SDLWindow);
		m_IsTextInputActive = false;
		m_TextInputFocusWindow = nullptr;
	}

	if (m_IsInitialized) {
		// Window cleanup is done in reset/shutdown
	}
	fprintf(stderr, "DEBUG: SDL3GameEngine::~SDL3GameEngine() destroyed\n");
}

/**
 * From GameEngine: init() - initialize subsystems
 * 
 * GeneralsX @bugfix felipebraz 16/02/2026
 * Simplified to follow fighter19 pattern - SDL3/Vulkan initialized in SDL3Main.cpp
 * before GameEngine is created. This init() only delegates to parent GameEngine::init().
 * ApplicationHWnd and TheSDL3Window are already set by main() before this is called.
 */
void SDL3GameEngine::init(void)
{
	fprintf(stderr, "INFO: SDL3GameEngine::init() starting\n");

	if (TheGlobalData && TheGlobalData->m_headless) {
		// GeneralsX @bugfix Copilot 17/05/2026 Allow headless replay path to initialize engine subsystems without an SDL window.
		fprintf(stderr, "INFO: SDL3GameEngine::init() headless mode - skipping SDL window binding\n");
		m_SDLWindow = nullptr;
		m_IsInitialized = true;
		m_IsActive = true;
		GameEngine::init();
		return;
	}

	// Verify window was created by SDL3Main.cpp
	extern SDL_Window* TheSDL3Window;
	extern HWND ApplicationHWnd;
	
	if (!TheSDL3Window || !ApplicationHWnd) {
		fprintf(stderr, "FATAL: SDL3 window not initialized before GameEngine::init()\n");
		fprintf(stderr, "FATAL: TheSDL3Window=%p, ApplicationHWnd=%p\n", TheSDL3Window, ApplicationHWnd);
		return;
	}

	// Store window reference locally
	m_SDLWindow = TheSDL3Window;
	m_IsInitialized = true;
	m_IsActive = true;

#if defined(TARGET_OS_IPHONE) && TARGET_OS_IPHONE
	// Lifecycle events can fire outside the poll cycle on iOS; catch them
	// immediately so rendering halts before the process is suspended.
	SDL_AddEventWatch(iosLifecycleWatcher, nullptr);
#endif

	fprintf(stderr, "INFO: SDL3GameEngine using pre-initialized window\n");

	// Call parent init to initialize game subsystems
	GameEngine::init();
}

/**
 * From GameEngine: reset() - reset system to starting state
 */
void SDL3GameEngine::reset(void)
{
	fprintf(stderr, "DEBUG: SDL3GameEngine::reset()\n");
	if (m_SDLWindow && m_IsTextInputActive) {
		SDL_StopTextInput(m_SDLWindow);
		m_IsTextInputActive = false;
		m_TextInputFocusWindow = nullptr;
	}
	GameEngine::reset();
}

/**
 * From GameEngine: update() - per-frame update
 */
void SDL3GameEngine::update(void)
{
#if defined(__APPLE__)
	// GeneralsX @performance msudario 10/10/2026 Drain autoreleased Cocoa/Metal objects each frame.
	// In tight C++ loops that don't return to CFRunLoop, undrained autorelease pools cause
	// resident memory to grow to ~3 GB+ over long iPad sessions until iOS Jetsam terminates the process.
	void *autoReleasePool = objc_autoreleasePoolPush();
#endif

	pollSDL3Events();
#if defined(TARGET_OS_IPHONE) && TARGET_OS_IPHONE
	// GeneralsX @performance msudario 17/10/2026 Adaptive frame rate throttling:
	// Throttle static shell menus to 60 FPS to prevent battery drain and thermal buildup.
	// Restore full 120 FPS high refresh rate in active matches.
	if (TheGameLogic && TheFramePacer && TheGlobalData) {
		static bool s_wasInShell = false;
		const bool inShell = TheGameLogic->isInShellGame() || !TheGameLogic->isInGame();
		if (inShell != s_wasInShell) {
			s_wasInShell = inShell;
			if (inShell) {
				TheFramePacer->setFramesPerSecondLimit(60);
			} else {
				TheFramePacer->setFramesPerSecondLimit(TheGlobalData->m_framesPerSecondLimit);
			}
		}
	}

	// Pause sim + render while backgrounded OR inactive (see iosLifecycleWatcher).
	// Acquiring a Metal drawable in these windows fights iOS for the layer and,
	// across repeated suspend/switcher cycles, crashes MoltenVK. Keep polling so
	// we still catch the resume events; just don't touch the GPU.
	if (iosShouldPauseRendering()) {
#if defined(__APPLE__)
		if (autoReleasePool) {
			objc_autoreleasePoolPop(autoReleasePool);
		}
#endif
		SDL_Delay(50);
		return;
	}
#endif

	{
#if defined(TARGET_OS_IPHONE) && TARGET_OS_IPHONE
		std::lock_guard<std::mutex> renderLock(s_renderLifecycleMutex);
		if (iosShouldPauseRendering()) {
#if defined(__APPLE__)
			if (autoReleasePool) {
				objc_autoreleasePoolPop(autoReleasePool);
			}
#endif
			return;
		}
#endif
		GameEngine::update();
	}

#if defined(__APPLE__)
	if (autoReleasePool) {
		objc_autoreleasePoolPop(autoReleasePool);
	}
#endif
}

/**
 * From GameEngine: execute() - main game loop
 */
void SDL3GameEngine::execute(void)
{
	fprintf(stderr, "INFO: SDL3GameEngine::execute() - entering main loop\n");
	GameEngine::execute();
	fprintf(stderr, "INFO: SDL3GameEngine::execute() - exited main loop\n");
}

/**
 * From GameEngine: serviceWindowsOS() - native OS service
 * On Linux, process SDL3 events
 */
void SDL3GameEngine::serviceWindowsOS(void)
{
	pollSDL3Events();
}

/**
 * Check if game has OS focus
 */
Bool SDL3GameEngine::isActive(void)
{
	return m_IsActive;
}

/**
 * Set OS focus status
 */
void SDL3GameEngine::setIsActive(Bool isActive)
{
	m_IsActive = isActive;
}

/**
 * Poll and process SDL3 events
 * Handles keyboard, mouse, window, and quit events
 */
void SDL3GameEngine::pollSDL3Events(void)
{
	if (!m_SDLWindow) {
		return;
	}

	updateTextInputState();

	SDL_Event event;
	while (SDL_PollEvent(&event)) {
		switch (event.type) {
			case SDL_EVENT_QUIT:
				m_quitting = true;
				break;

			case SDL_EVENT_WINDOW_CLOSE_REQUESTED:
				m_quitting = true;
				break;

			case SDL_EVENT_WINDOW_FOCUS_GAINED:
				m_IsActive = true;
				if (TheMouse) {
					TheMouse->regainFocus();
					TheMouse->refreshCursorCapture();
				}
				break;

			case SDL_EVENT_WINDOW_FOCUS_LOST:
				m_IsActive = false;
				if (m_IsTextInputActive) {
					SDL_StopTextInput(m_SDLWindow);
					m_IsTextInputActive = false;
					m_TextInputFocusWindow = nullptr;
				}
				if (TheMouse) {
#if defined(TARGET_OS_IPHONE) && TARGET_OS_IPHONE
					SDL3Mouse* mouse = dynamic_cast<SDL3Mouse*>(TheMouse);
					if (mouse && m_SDLWindow) {
						resetTouchState(mouse, m_SDLWindow);
					}
#endif
					TheMouse->loseFocus();
				}
				break;

#if defined(TARGET_OS_IPHONE) && TARGET_OS_IPHONE
			// App suspension/resume: mirror the desktop focus handling so audio
			// and mouse state pause cleanly (the render gate lives in update()).
			case SDL_EVENT_DID_ENTER_BACKGROUND:
				m_IsActive = false;
				if (TheMouse) {
					SDL3Mouse* mouse = dynamic_cast<SDL3Mouse*>(TheMouse);
					if (mouse && m_SDLWindow) {
						resetTouchState(mouse, m_SDLWindow);
					}
					TheMouse->loseFocus();
				}
				if (TheAudio) {
					TheAudio->flushUnusedAudioBuffers();
				}
				break;

			case SDL_EVENT_DID_ENTER_FOREGROUND:
				m_IsActive = true;
				if (TheMouse) {
					TheMouse->regainFocus();
					TheMouse->refreshCursorCapture();
				}
				break;

			case SDL_EVENT_LOW_MEMORY:
				fprintf(stderr, "WARNING: iOS Low Memory Warning (SDL_EVENT_LOW_MEMORY) received! Purging audio and texture caches...\n");
				if (TheAudio) {
					TheAudio->flushUnusedAudioBuffers();
				}
				break;
#endif

			case SDL_EVENT_WINDOW_MOUSE_ENTER:
				if (TheMouse) {
					TheMouse->onCursorMovedInside();
				}
				break;

			case SDL_EVENT_WINDOW_MOUSE_LEAVE:
				if (TheMouse) {
					TheMouse->onCursorMovedOutside();
				}
				break;

			case SDL_EVENT_KEY_DOWN:
			case SDL_EVENT_KEY_UP:
				// Fighter19 pattern: direct addSDLEvent() call
				// GeneralsX @refactor felipebraz 16/02/2026 Simplified event routing
				if (TheKeyboard) {
					SDL3Keyboard* keyboard = dynamic_cast<SDL3Keyboard*>(TheKeyboard);
					if (keyboard) {
						keyboard->addSDLEvent(&event);
					}
				}
				break;

			case SDL_EVENT_TEXT_INPUT:
				forwardTextInputEvent(event.text.text);
				break;

			case SDL_EVENT_MOUSE_MOTION:
			case SDL_EVENT_MOUSE_BUTTON_DOWN:
			case SDL_EVENT_MOUSE_BUTTON_UP:
			case SDL_EVENT_MOUSE_WHEEL:
#if defined(TARGET_OS_IPHONE) && TARGET_OS_IPHONE
				// Belt-and-braces: drop SDL's own touch-synthesized mouse events.
				// The gesture translator owns all touch->mouse conversion; double
				// delivery would produce phantom second clicks.
				if (event.motion.which == SDL_TOUCH_MOUSEID) {
					break;
				}
#endif
				// Fighter19 pattern: direct addSDLEvent() call with raw SDL_Event
				// GeneralsX @refactor felipebraz 16/02/2026 Simplified event routing
				if (TheMouse) {
					SDL3Mouse* mouse = dynamic_cast<SDL3Mouse*>(TheMouse);
					if (mouse) {
						mouse->addSDLEvent(&event);
					}
				}
				break;

#if defined(TARGET_OS_IPHONE) && TARGET_OS_IPHONE
			case SDL_EVENT_FINGER_DOWN:
			case SDL_EVENT_FINGER_MOTION:
			case SDL_EVENT_FINGER_UP:
			case SDL_EVENT_FINGER_CANCELED:
				if (TheMouse && m_SDLWindow) {
					SDL3Mouse* mouse = dynamic_cast<SDL3Mouse*>(TheMouse);
					if (mouse) {
						handleTouchEvent(mouse, m_SDLWindow, event);
					}
				}
				break;
#endif

			case SDL_EVENT_WINDOW_RESIZED:
				handleWindowEvent(event.window);
				break;

			// GeneralsX @feature msudario 17/10/2026 Physical controller support (Backbone One, Razer Kishi, Xbox, PS5)
			case SDL_EVENT_GAMEPAD_ADDED: {
				SDL_Gamepad* pad = SDL_OpenGamepad(event.gdevice.which);
				if (pad) {
					fprintf(stderr, "INFO: Gamepad connected: %s\n", SDL_GetGamepadName(pad));
				}
				break;
			}

			case SDL_EVENT_GAMEPAD_REMOVED: {
				SDL_Gamepad* pad = SDL_GetGamepadFromID(event.gdevice.which);
				if (pad) {
					fprintf(stderr, "INFO: Gamepad disconnected: %s\n", SDL_GetGamepadName(pad));
					SDL_CloseGamepad(pad);
				}
				break;
			}

			case SDL_EVENT_GAMEPAD_BUTTON_DOWN:
			case SDL_EVENT_GAMEPAD_BUTTON_UP: {
				const bool down = (event.type == SDL_EVENT_GAMEPAD_BUTTON_DOWN);
				switch (event.gbutton.button) {
					case SDL_GAMEPAD_BUTTON_SOUTH: // A -> Left Click
						if (TheMouse && m_SDLWindow) {
							float mx = 0.0f, my = 0.0f;
							SDL_GetMouseState(&mx, &my);
							sendSyntheticMouse(dynamic_cast<SDL3Mouse*>(TheMouse), m_SDLWindow,
							                   down ? SDL_EVENT_MOUSE_BUTTON_DOWN : SDL_EVENT_MOUSE_BUTTON_UP,
							                   mx, my, SDL_BUTTON_LEFT);
						}
						break;
					case SDL_GAMEPAD_BUTTON_EAST: // B -> Right Click
						if (TheMouse && m_SDLWindow) {
							float mx = 0.0f, my = 0.0f;
							SDL_GetMouseState(&mx, &my);
							sendSyntheticMouse(dynamic_cast<SDL3Mouse*>(TheMouse), m_SDLWindow,
							                   down ? SDL_EVENT_MOUSE_BUTTON_DOWN : SDL_EVENT_MOUSE_BUTTON_UP,
							                   mx, my, SDL_BUTTON_RIGHT);
						}
						break;
					case SDL_GAMEPAD_BUTTON_WEST: // X -> Scatter
						if (down && TheMessageStream) {
							TheMessageStream->appendMessage(GameMessage::MSG_META_SCATTER);
						}
						break;
					case SDL_GAMEPAD_BUTTON_NORTH: // Y -> Select All
						if (down && TheMessageStream) {
							TheMessageStream->appendMessage(GameMessage::MSG_META_SELECT_ALL);
						}
						break;
					case SDL_GAMEPAD_BUTTON_DPAD_UP: // Up -> Stop
						if (down && TheMessageStream) {
							TheMessageStream->appendMessage(GameMessage::MSG_META_STOP);
						}
						break;
					case SDL_GAMEPAD_BUTTON_DPAD_DOWN: // Down -> Radar Event
						if (down && TheMessageStream) {
							TheMessageStream->appendMessage(GameMessage::MSG_META_VIEW_LAST_RADAR_EVENT);
						}
						break;
					case SDL_GAMEPAD_BUTTON_DPAD_LEFT: // Left -> Home Base
						if (down && TheMessageStream) {
							TheMessageStream->appendMessage(GameMessage::MSG_META_VIEW_COMMAND_CENTER);
						}
						break;
					case SDL_GAMEPAD_BUTTON_DPAD_RIGHT: // Right -> Reset Camera
						if (down && TheMessageStream) {
							TheMessageStream->appendMessage(GameMessage::MSG_META_CAMERA_RESET);
						}
						break;
					case SDL_GAMEPAD_BUTTON_LEFT_SHOULDER: // L1 -> Zoom Out
						if (down && TheMouse && m_SDLWindow) {
							float mx = 0.0f, my = 0.0f;
							SDL_GetMouseState(&mx, &my);
							sendSyntheticMouse(dynamic_cast<SDL3Mouse*>(TheMouse), m_SDLWindow,
							                   SDL_EVENT_MOUSE_WHEEL, mx, my, 0, -1.0f);
						}
						break;
					case SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER: // R1 -> Zoom In
						if (down && TheMouse && m_SDLWindow) {
							float mx = 0.0f, my = 0.0f;
							SDL_GetMouseState(&mx, &my);
							sendSyntheticMouse(dynamic_cast<SDL3Mouse*>(TheMouse), m_SDLWindow,
							                   SDL_EVENT_MOUSE_WHEEL, mx, my, 0, 1.0f);
						}
						break;
					default:
						break;
				}
				break;
			}

			case SDL_EVENT_GAMEPAD_AXIS_MOTION: {
				const Sint16 val = event.gaxis.value;
				const Sint16 deadzone = 8000;
				if (event.gaxis.axis == SDL_GAMEPAD_AXIS_LEFTX || event.gaxis.axis == SDL_GAMEPAD_AXIS_LEFTY) {
					if (TheTacticalView && abs(val) > deadzone) {
						Coord2D offset;
						offset.x = (event.gaxis.axis == SDL_GAMEPAD_AXIS_LEFTX) ? ((float)val / 32767.0f * 20.0f) : 0.0f;
						offset.y = (event.gaxis.axis == SDL_GAMEPAD_AXIS_LEFTY) ? ((float)val / 32767.0f * 20.0f) : 0.0f;
						TheTacticalView->userScrollBy(&offset);
					}
				}
				break;
			}

			default:
				// Ignore other events for now
				break;
		}

		updateTextInputState();
	}

#if defined(TARGET_OS_IPHONE) && TARGET_OS_IPHONE
	// Poll the long-press timer every frame; a stationary finger emits no events.
	if (TheMouse && m_SDLWindow) {
		SDL3Mouse* touchMouse = dynamic_cast<SDL3Mouse*>(TheMouse);
		if (touchMouse) {
			updateTouchLongPress(touchMouse, m_SDLWindow);
			updateTouchPanInertia();
		}
	}
#endif
}

// GeneralsX @bugfix felipebraz 01/04/2026 Enable SDL text input only while an entry gadget owns focus.
void SDL3GameEngine::updateTextInputState(void)
{
	if (!m_SDLWindow || !TheWindowManager) {
		return;
	}

	GameWindow* focusedWindow = TheWindowManager->winGetFocus();
	const Bool wantsTextInput =
		focusedWindow != nullptr && BitIsSet(focusedWindow->winGetStyle(), GWS_ENTRY_FIELD);

	if (wantsTextInput) {
		if (!m_IsTextInputActive) {
			if (SDL_StartTextInput(m_SDLWindow)) {
				m_IsTextInputActive = true;
			}
		}
		m_TextInputFocusWindow = focusedWindow;
	} else {
		if (m_IsTextInputActive) {
			SDL_StopTextInput(m_SDLWindow);
			m_IsTextInputActive = false;
		}
		m_TextInputFocusWindow = nullptr;
	}
}

// GeneralsX @bugfix felipebraz 01/04/2026 Forward SDL UTF-8 text input through existing GWM_IME_CHAR path.
void SDL3GameEngine::forwardTextInputEvent(const char* utf8Text)
{
	if (!utf8Text || !TheWindowManager) {
		return;
	}

	// GeneralsX @bugfix felipebraz 01/04/2026 Use tracked text-input focus window to keep SDL text delivery stable.
	GameWindow* targetWindow = m_TextInputFocusWindow;
	if (!targetWindow || !BitIsSet(targetWindow->winGetStyle(), GWS_ENTRY_FIELD)) {
		return;
	}

	const size_t textLength = strlen(utf8Text);
	size_t offset = 0;
	while (offset < textLength) {
		UnsignedInt codepoint = 0;
		if (!DecodeNextUtf8Codepoint(utf8Text, textLength, offset, codepoint)) {
			continue;
		}

		// GeneralsX @bugfix felipebraz 01/04/2026 Clamp IME char forwarding to BMP and reject UTF-16 surrogate range.
		if (codepoint == 0 || codepoint > 0x10FFFFU) {
			continue;
		}

		if (codepoint >= 0xD800U && codepoint <= 0xDFFFU) {
			continue;
		}

		if (codepoint > 0xFFFFU) {
			continue;
		}

		const WideChar wideCharacter = static_cast<WideChar>(codepoint);
		TheWindowManager->winSendInputMsg(targetWindow, GWM_IME_CHAR, static_cast<WindowMsgData>(wideCharacter), 0);
	}
}

/**
 * Handle keyboard event -dispatch to Keyboard manager
 * TheSuperHackers @build 10/02/2026 BenderAI - Phase 1.5 event wiring
 */
void SDL3GameEngine::handleKeyboardEvent(const SDL_KeyboardEvent& event)
{
	// Dispatch to SDL3Keyboard if available
	if (TheKeyboard) {
		SDL3Keyboard* sdlKeyboard = dynamic_cast<SDL3Keyboard*>(TheKeyboard);
		if (sdlKeyboard) {
			sdlKeyboard->addSDL3KeyEvent(event);
		}
	}
}

/**
 * Handle mouse motion event - dispatch to Mouse manager
 * TheSuperHackers @build 10/02/2026 BenderAI - Phase 1.5 event wiring
 */
void SDL3GameEngine::handleMouseMotionEvent(const SDL_MouseMotionEvent& event)
{
	// Dispatch to SDL3Mouse if available
	if (TheMouse) {
		SDL3Mouse* sdlMouse = dynamic_cast<SDL3Mouse*>(TheMouse);
		if (sdlMouse) {
			sdlMouse->addSDL3MouseMotionEvent(event);
		}
	}
}

/**
 * Handle mouse button event - dispatch to Mouse manager
 * TheSuperHackers @build 10/02/2026 BenderAI - Phase 1.5 event wiring
 */
void SDL3GameEngine::handleMouseButtonEvent(const SDL_MouseButtonEvent& event)
{
	// Dispatch to SDL3Mouse if available
	if (TheMouse) {
		SDL3Mouse* sdlMouse = dynamic_cast<SDL3Mouse*>(TheMouse);
		if (sdlMouse) {
			sdlMouse->addSDL3MouseButtonEvent(event);
		}
	}
}

/**
 * Handle mouse wheel event - dispatch to Mouse manager
 * TheSuperHackers @build 10/02/2026 BenderAI - Phase 1.5 event wiring
 */
void SDL3GameEngine::handleMouseWheelEvent(const SDL_MouseWheelEvent& event)
{
	// Dispatch to SDL3Mouse if available
	if (TheMouse) {
		SDL3Mouse* sdlMouse = dynamic_cast<SDL3Mouse*>(TheMouse);
		if (sdlMouse) {
			sdlMouse->addSDL3MouseWheelEvent(event);
		}
	}
}

/**
 * Handle window event (resize, etc.)
 */
void SDL3GameEngine::handleWindowEvent(const SDL_WindowEvent& event)
{
	// TODO: Phase 2 - Handle window resize, notify graphics subsystem
	// fprintf(stderr, "DEBUG: Window event (type=%d)\n", event.type);
}

/**
 * Factory Methods for GameEngine subsystems
 * TheSuperHackers @build felipebraz 13/02/2026
 * Implementations in .cpp to provide complete type definitions and avoid circular includes
 */

LocalFileSystem *SDL3GameEngine::createLocalFileSystem(void)
{
	fprintf(stderr, "INFO: SDL3GameEngine::createLocalFileSystem() -> StdLocalFileSystem\n");
	return NEW StdLocalFileSystem;
}

ArchiveFileSystem *SDL3GameEngine::createArchiveFileSystem(void)
{
	fprintf(stderr, "INFO: SDL3GameEngine::createArchiveFileSystem() -> StdBIGFileSystem\n");
	return NEW StdBIGFileSystem;
}

GameLogic *SDL3GameEngine::createGameLogic(void)
{
	fprintf(stderr, "INFO: SDL3GameEngine::createGameLogic() -> W3DGameLogic\n");
	return NEW W3DGameLogic;
}

GameClient *SDL3GameEngine::createGameClient(void)
{
	fprintf(stderr, "INFO: SDL3GameEngine::createGameClient() -> W3DGameClient\n");
	return NEW W3DGameClient;
}

ModuleFactory *SDL3GameEngine::createModuleFactory(void)
{
	fprintf(stderr, "INFO: SDL3GameEngine::createModuleFactory() -> W3DModuleFactory\n");
	return NEW W3DModuleFactory;
}

ThingFactory *SDL3GameEngine::createThingFactory(void)
{
	fprintf(stderr, "INFO: SDL3GameEngine::createThingFactory() -> W3DThingFactory\n");
	return NEW W3DThingFactory;
}

FunctionLexicon *SDL3GameEngine::createFunctionLexicon(void)
{
	fprintf(stderr, "INFO: SDL3GameEngine::createFunctionLexicon() -> W3DFunctionLexicon\n");
	return NEW W3DFunctionLexicon;
}

// GeneralsX @bugfix Copilot 15/04/2026 Match upstream GameEngine pure-virtual signature after sync.
Radar *SDL3GameEngine::createRadar(Bool dummy)
{
	// GeneralsX @bugfix fbraz 04/05/2026 Respect headless mode and create dummy radar.
	// Upstream reference: Win32GameEngine headless factory behavior, TheSuperHackers/GeneralsGameCode
	// https://github.com/TheSuperHackers/GeneralsGameCode
	if (dummy) {
		fprintf(stderr, "INFO: SDL3GameEngine::createRadar() -> RadarDummy (headless)\n");
		return NEW RadarDummy;
	}
	fprintf(stderr, "INFO: SDL3GameEngine::createRadar() -> W3DRadar\n");
	return NEW W3DRadar;
}

// GeneralsX @bugfix Copilot 24/03/2026 Match upstream GameEngine pure-virtual signature after sync.
ParticleSystemManager* SDL3GameEngine::createParticleSystemManager(Bool dummy)
{
	// GeneralsX @bugfix fbraz 04/05/2026 Respect headless mode and create dummy particle manager.
	if (dummy) {
		fprintf(stderr, "INFO: SDL3GameEngine::createParticleSystemManager() -> ParticleSystemManagerDummy (headless)\n");
		return NEW ParticleSystemManagerDummy;
	}
	fprintf(stderr, "INFO: SDL3GameEngine::createParticleSystemManager() -> W3DParticleSystemManager\n");
	return NEW W3DParticleSystemManager;
}

WebBrowser *SDL3GameEngine::createWebBrowser(void)
{
	// WebBrowser uses Windows COM (CComObject<W3DWebBrowser>)
	// Not available on Linux - return nullptr
	fprintf(stderr, "WARNING: WebBrowser not available on Linux platform\n");
	return nullptr;
}

/**
 * Factory method: AudioManager
 * Select audio backend based on compile flags
 * GeneralsX @bugfix Copilot 15/04/2026 Match upstream GameEngine pure-virtual signature after sync.
 */
AudioManager *SDL3GameEngine::createAudioManager(Bool dummy)
{
	(void)dummy;
	fprintf(stderr, "INFO: SDL3GameEngine::createAudioManager()\n");

#ifdef SAGE_USE_OPENAL
	fprintf(stderr, "INFO: Creating OpenAL audio backend\n");
	return new OpenALAudioManager();
#else
	fprintf(stderr, "INFO: Audio backend not available (SAGE_USE_OPENAL not defined)\n");
	fprintf(stderr, "WARNING: Falls back to parent implementation or silent mode\n");
	return GameEngine::createAudioManager();  // Call parent (may return stub)
#endif
}

#endif // !_WIN32

