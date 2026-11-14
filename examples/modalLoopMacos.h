#ifndef ION_EXAMPLE_MODAL_LOOP_MACOS_H
#define ION_EXAMPLE_MODAL_LOOP_MACOS_H

// Opens AppKit's own loops in an ion app from outside MS code, for examples/modalLoopMacos.ms.
// Counts one event of a kind: 0 frame, 1 interval run.
void mlCount(int kind);
// Starts one 2 s scenario: 0 control, 1 a popup menu tracking, 2 an NSAlert running modal; both
// opened from the main queue, as AppKit opens the menu bar's menus from its event dispatch.
void mlRun(int scenario);
// Nonzero once the last started scenario has printed its line.
int  mlDone(void);
// 0 when every scenario passed.
int  mlFailures(void);

#endif
