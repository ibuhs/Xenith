/*
 * What an emulated controller reads. xemu fills it from SDL; here core_main.c does, with what the part hands over.
 *
 * Copyright 2026 the Xenith project. GPL-2.0-or-later, like xemu.
 */
#ifndef XEMU_INPUT_H
#define XEMU_INPUT_H

#include <stdbool.h>
#include <stdint.h>

#define DRIVER_DUKE "usb-xbox-gamepad"
#define DRIVER_S "usb-xbox-gamepad-s"

enum controller_state_buttons_mask {
    CONTROLLER_BUTTON_A          = (1 << 0),
    CONTROLLER_BUTTON_B          = (1 << 1),
    CONTROLLER_BUTTON_X          = (1 << 2),
    CONTROLLER_BUTTON_Y          = (1 << 3),
    CONTROLLER_BUTTON_DPAD_LEFT  = (1 << 4),
    CONTROLLER_BUTTON_DPAD_UP    = (1 << 5),
    CONTROLLER_BUTTON_DPAD_RIGHT = (1 << 6),
    CONTROLLER_BUTTON_DPAD_DOWN  = (1 << 7),
    CONTROLLER_BUTTON_BACK       = (1 << 8),
    CONTROLLER_BUTTON_START      = (1 << 9),
    CONTROLLER_BUTTON_WHITE      = (1 << 10),
    CONTROLLER_BUTTON_BLACK      = (1 << 11),
    CONTROLLER_BUTTON_LSTICK     = (1 << 12),
    CONTROLLER_BUTTON_RSTICK     = (1 << 13),
};

enum controller_state_axis_index {
    CONTROLLER_AXIS_LTRIG,
    CONTROLLER_AXIS_RTRIG,
    CONTROLLER_AXIS_LSTICK_X,
    CONTROLLER_AXIS_LSTICK_Y,
    CONTROLLER_AXIS_RSTICK_X,
    CONTROLLER_AXIS_RSTICK_Y,
    CONTROLLER_AXIS__COUNT,
};

typedef struct ControllerState {
    uint16_t buttons;
    int16_t axis[CONTROLLER_AXIS__COUNT]; /* triggers from 0 to 32767 */
    uint16_t rumble_l, rumble_r;
    int bound;
    void *device; /* the USB hub inside the controller, or NULL */
} ControllerState;

ControllerState *xemu_input_get_bound(int index);
void xemu_input_update_controller(ControllerState *state);
void xemu_input_update_rumble(ControllerState *state);
int xemu_input_get_test_mode(void);

#endif
