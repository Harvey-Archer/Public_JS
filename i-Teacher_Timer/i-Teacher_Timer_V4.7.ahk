/*
================================================================================
    i-Teacher Timer V4.7.0-RC2
    A lightweight, always-on-top classroom timer for AutoHotkey v2.
    
    Features:
    - Scheduled lesson auto-start for Blocks 4 (15:45), 5 (17:30), and 6 (19:15)
    - Dynamic text scaling for multi-line lesson parts
    - Compact 199x269 footprint with vertical progress rail
    - Safe-click interactive buttons (Info and Close)
    - Full UTF-8 support for lesson files
    - @reminder: custom alerts with full-screen red flashing display
    - Dual-eligibility keyboard zoom scoping (ITT-V47-F02: active HUD or hovered HUD)
    
    Hotkeys:
    - F8        : Start / Pause the timer / Dismiss @reminder
    - F9        : Skip to the next section (disabled during @reminder)
    - F10       : Add 2 minutes (disabled during @reminder)
    - F11       : Remove 2 minutes (disabled during @reminder)
    - F12       : End the lesson early
    - Ctrl+Alt+R: Restart current section
    - Ctrl+Alt+H: Show / Hide the timer HUD
    - Ctrl+Alt+C: Toggle click-through mode
    - Ctrl+Alt+O: Open a new lesson plan
    - Ctrl+MouseWheel / Ctrl+Plus/Minus: Scale UI dynamically
================================================================================
*/

#Requires AutoHotkey v2.0
#SingleInstance Force
#UseHook True
InstallKeybdHook
; Scheduled lesson auto-start times, local computer time.
; Format: HHmm using a 24-hour clock.
; Change only the values below to edit the schedule.
global AutoStartSchedule := [
    {block: "Block 4", time: "1545"},
    {block: "Block 5", time: "1730"},
    {block: "Block 6", time: "1915"}
]

global sessionEverStarted := false
global autoStartTriggeredToday := Map()
global schedulerDateKey := ""
global schedulerInProgress := false
global lastStartSource := ""
global customTimeProvider := ""

Persistent

global UI_Scale := 1.0
global UI_BaseW := 199, UI_BaseH := 269
global UI_W := UI_BaseW, UI_H := UI_BaseH
global ctrlBase := Map()

global lesson := [], idx := 1, remain := 0, duration := 0, lastTick := 0
global currentLessonPath := ""
global paused := true, transitioning := false, warned := false
global visible := true, clickThrough := false, gx := "", gy := ""
global tipVisible := false
global warningResetPending := false
global reminderBg := "", reminderTxt := "", flashTimerRunning := false, flashState := 0

AddScaledProgress(hudObj, bx, by, bw, bh, options, value) {
    global UI_Scale, ctrlBase
    x := Round(bx * UI_Scale), y := Round(by * UI_Scale), w := Round(bw * UI_Scale), h := Round(bh * UI_Scale)
    ctrl := hudObj.AddProgress("x" x " y" y " w" w " h" h " " options, value)
    ctrlBase[ctrl] := {x: bx, y: by, w: bw, h: bh, isText: false}
    return ctrl
}

AddScaledText(hudObj, bx, by, bw, bh, options, text, fontOptions, fontSize, fontFace) {
    global UI_Scale, ctrlBase
    x := Round(bx * UI_Scale), y := Round(by * UI_Scale), w := Round(bw * UI_Scale), h := Round(bh * UI_Scale)
    fs := Round(fontSize * UI_Scale)
    hudObj.SetFont("s" fs " " fontOptions, fontFace)
    ctrl := hudObj.AddText("x" x " y" y " w" w " h" h " " options, text)
    ctrlBase[ctrl] := {x: bx, y: by, w: bw, h: bh, isText: true, fs: fontSize, fo: fontOptions, ff: fontFace}
    return ctrl
}

global hud := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale")
hud.BackColor := "EDEDED", hud.MarginX := 0, hud.MarginY := 0

global infoHud := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x20 +Owner" hud.Hwnd)
infoHud.BackColor := "EDEDED"
infoHud.MarginX := 8, infoHud.MarginY := 8
infoHud.SetFont("s8 norm", "Segoe UI")
global infoHudText := infoHud.AddText("c111827", "F8   Pause / Dismiss`nF9   Next section`nF10  Add 2 minutes`nF11  Remove 2 minutes`nCtrl+Plus/Minus  Scale UI")

; Exact reference footprint: 199 x 269 physical pixels.
; Progress rail is now on the left and 300% wider than the previous 5 px rail.
global rail := AddScaledProgress(hud, 8, 26, 15, 182, "Vertical Range0-100 c2563EB BackgroundD1D5DB", 100)

global titleTxt := AddScaledText(hud, 31, 15, 158, 55, "Center c111827", "LESSON CUE TIMER", "bold", 11, "Segoe UI")
global timeTxt := AddScaledText(hud, 28, 75, 164, 65, "Center 0x200 c0F172A", "00:00", "bold", 33, "Segoe UI")
global nextTxt := AddScaledText(hud, 31, 155, 158, 55, "Center c334155", "-", "norm", 11, "Segoe UI")

global bottomRule := AddScaledProgress(hud, 31, 226, 158, 1, "Range0-100 cCBD5E1 BackgroundCBD5E1", 100)
global statusTxt := AddScaledText(hud, 31, 236, 109, 20, "Center 0x200 c1E3A8A", "PAUSED  1/1", "bold", 7, "Segoe UI")

global infoTxt := AddScaledText(hud, 140, 235, 20, 22, "Center 0x200 c2563EB", "ⓘ", "bold", 11, "Segoe UI Symbol")
infoTxt.OnEvent("Click", ToggleShortcutTip)

global closeTxt := AddScaledText(hud, 167, 234, 22, 22, "Center 0x200 cDC2626", "⨂", "bold", 12, "Segoe UI Symbol")
closeTxt.OnEvent("Click", (*) => ExitApp())

; Reminder overlay background (Progress control used for flashing without affecting footer)
global reminderBg := hud.AddProgress("x0 y0 w" UI_W " h" Round(226 * UI_Scale) " BackgroundDC2626 Hidden", 0)
ctrlBase[reminderBg] := {x: 0, y: 0, w: UI_BaseW, h: 226, isText: false, isReminderBg: true}

; Reminder text (no 0x200 so it wraps, manually centered vertically)
hud.SetFont("s18 bold", "Segoe UI")
global reminderTxt := hud.AddText("x0 y0 w" UI_W " h" Round(226 * UI_Scale) " Center BackgroundTrans cFFFFFF Hidden", "")
ctrlBase[reminderTxt] := {x: 0, y: 0, w: UI_BaseW, h: 226, isText: false, isReminderTxt: true}

BuildTray()
OnMessage(0x84, DragHUD)
loop {
    startDir := GetLessonDir()
    lessonPath := FileSelect(3, startDir, "Choose lesson", "Lesson plans (*.txt)")
    if !lessonPath
        ExitApp()
    if LoadLesson(lessonPath)
        break
}
ShowHUD()
UpdateHUD()
SetTimer(Tick, 200)
SetTimer(CheckScheduledAutoStart, 1000)

RegisterHotkeys()

RegisterHotkeys() {
    ; Global Timer Controls (F8-F12, section restart, HUD toggle, click-through, open lesson)
    ; Explicitly reset HotIf to ensure global context for standard timer hotkeys
    HotIf
    Hotkey("F8", (*) => TogglePause(), "On")
    Hotkey("F9", (*) => NextSection(), "On")
    Hotkey("F10", (*) => Adjust(120), "On")
    Hotkey("F11", (*) => Adjust(-120), "On")
    Hotkey("F12", (*) => Finish(), "On")
    Hotkey("^!r", (*) => StartSection(true), "On")
    Hotkey("^!h", (*) => ToggleHUD(), "On")
    Hotkey("^!c", (*) => ToggleClicks(), "On")
    Hotkey("^!o", (*) => OpenLesson(), "On")
    
    ; Keyboard Zoom Controls (Restricted via ITT-V47-F02: Active HUD or hovered HUD)
    HotIf (*) => IsKeyboardZoomEligible()
    Hotkey("^NumpadAdd", (*) => ScaleUI(0.1), "On")
    Hotkey("^NumpadSub", (*) => ScaleUI(-0.1), "On")
    Hotkey("^=", (*) => ScaleUI(0.1), "On")
    Hotkey("^-", (*) => ScaleUI(-0.1), "On")
    HotIf
    
    ; Scaling Hotkeys (Ctrl+MouseWheel only active when pointer is inside HUD rectangle)
    ; Uses strict screen-coordinate containment instead of HWND-only hover check.
    ; CoordMode "Screen" is set inside IsPointerInsideHUD() at evaluation time.
    HotIf (*) => IsPointerInsideHUD()
    Hotkey("^WheelUp", (*) => ScaleUI(0.1), "On")
    Hotkey("^WheelDown", (*) => ScaleUI(-0.1), "On")
    HotIf
}

WinHover(hwnd) {
    MouseGetPos(,, &hoverWin)
    return hoverWin = hwnd
}

IsPointerInsideHUD() {
    ; Strict screen-coordinate containment check for Ctrl+MouseWheel eligibility.
    ; Uses CoordMode "Screen" for both mouse and window positions.
    ; Boundary rule: left/top inclusive, right/bottom exclusive.
    global hud, visible, clickThrough
    
    ; Reject if HUD is not visible or click-through is active
    if (!visible || clickThrough)
        return false
    
    ; Reject if HUD HWND is invalid or destroyed
    try {
        if (!hud.Hwnd)
            return false
        if !WinExist("ahk_id " hud.Hwnd)
            return false
    } catch {
        return false
    }
    
    ; Reject if the window is hidden (WS_VISIBLE not set)
    try {
        style := WinGetStyle("ahk_id " hud.Hwnd)
        if !(style & 0x10000000)  ; WS_VISIBLE
            return false
    } catch {
        return false
    }
    
    ; Get current mouse position in screen coordinates
    CoordMode("Mouse", "Screen")
    try {
        MouseGetPos(&mouseX, &mouseY)
    } catch {
        return false
    }
    
    ; Get current window rectangle in screen coordinates
    try {
        WinGetPos(&winX, &winY, &winW, &winH, "ahk_id " hud.Hwnd)
    } catch {
        return false
    }
    
    ; Reject if window has zero or negative dimensions
    if (winW <= 0 || winH <= 0)
        return false
    
    ; Strict containment: left/top inclusive, right/bottom exclusive
    return (mouseX >= winX && mouseX < winX + winW
         && mouseY >= winY && mouseY < winY + winH)
}

IsKeyboardZoomEligible(hotkeyName := "") {
    ; Dual-eligibility check for keyboard zoom hotkeys (Ctrl+=, Ctrl+-, Ctrl+NumpadAdd, Ctrl+NumpadSub).
    ; ITT-V47-F02: Restricted to active main HUD or physically hovered main HUD.
    ; Allowed when:
    ;   1. Main HUD is the active window (even if mouse pointer is outside HUD)
    ;   2. Physical mouse pointer is inside the main HUD rectangle (even if external app is active)
    ; Denied when:
    ;   - HUD is hidden (visible = false)
    ;   - Click-through mode is active (clickThrough = true)
    ;   - Pointer is over infoHud but outside main HUD
    ;   - Main HUD does not exist or has an invalid HWND
    global hud, visible, clickThrough

    if (!visible || clickThrough)
        return false

    try {
        if (!hud.Hwnd)
            return false
        hwnd := hud.Hwnd
        if (!WinExist("ahk_id " hwnd))
            return false
        if WinActive("ahk_id " hwnd)
            return true
    } catch {
        return false
    }

    return IsPointerInsideHUD()
}

ScaleUI(delta) {
    global UI_Scale
    newScale := UI_Scale + delta
    if (newScale >= 0.5 && newScale <= 3.0) {
        UI_Scale := newScale
        ApplyScale()
    }
}

BuildTray() {
    A_TrayMenu.Delete()
    A_TrayMenu.Add("Start / Pause`tF8", (*) => TogglePause())
    A_TrayMenu.Add("Next section`tF9", (*) => NextSection())
    A_TrayMenu.Add("Add 2 minutes`tF10", (*) => Adjust(120))
    A_TrayMenu.Add("Remove 2 minutes`tF11", (*) => Adjust(-120))
    A_TrayMenu.Add()
    A_TrayMenu.Add("Restart current section`tCtrl+Alt+R", (*) => StartSection(true))
    A_TrayMenu.Add("Show / Hide HUD`tCtrl+Alt+H", (*) => ToggleHUD())
    A_TrayMenu.Add("Toggle click-through`tCtrl+Alt+C", (*) => ToggleClicks())
    A_TrayMenu.Add("Open lesson plan`tCtrl+Alt+O", (*) => OpenLesson())
    A_TrayMenu.Add()
    A_TrayMenu.Add("Exit", (*) => ExitApp())
}
GetLessonDir() {
    global currentLessonPath
    lessonDir := A_ScriptDir "\lessons"
    if DirExist(lessonDir)
        return lessonDir
    if (IsSet(currentLessonPath) && currentLessonPath != "") {
        SplitPath(currentLessonPath, , &dir)
        if (dir != "" && DirExist(dir))
            return dir
    }
    return A_ScriptDir
}
ParseLessonFile(path, &parsedLesson, &errText) {
    parsedLesson := []
    errText := ""
    
    SplitPath(path, &fileName)
    if (fileName = "")
        fileName := path

    try {
        content := FileRead(path, "UTF-8")
    } catch {
        errText := "Unable to load lesson plan.`n`nFile: " fileName "`nReason: File not found or could not be read."
        return false
    }

    lineNum := 0
    Loop Parse, content, "`n", "`r" {
        lineNum++
        rawLine := A_LoopField
        trimmed := Trim(rawLine)
        
        ; Skip blank lines and comment lines (# and ;)
        if (trimmed = "" || SubStr(trimmed, 1, 1) = "#" || SubStr(trimmed, 1, 1) = ";")
            continue
            
        dispLine := StrLen(trimmed) > 60 ? SubStr(trimmed, 1, 57) "..." : trimmed

        ; Check for @reminder: syntax
        if (SubStr(trimmed, 1, 10) = "@reminder:") {
            reminderText := Trim(SubStr(trimmed, 11))
            if (reminderText = "") {
                errText := "Unable to load lesson plan.`n`nFile: " fileName "`nLine: " lineNum "`nEntry: " dispLine "`nReason: Reminder message cannot be empty.`nExpected: @reminder: Alert message"
                return false
            }
            parsedLesson.Push({name: reminderText, sec: 0, isReminder: true})
            continue
        }
        
        ; Pipe-delimited timed activities: Activity|minutes
        parts := StrSplit(trimmed, "|")
        if (parts.Length < 2) {
            errText := "Unable to load lesson plan.`n`nFile: " fileName "`nLine: " lineNum "`nEntry: " dispLine "`nReason: Missing delimiter '|'.`nExpected: Activity name|minutes"
            return false
        }
        if (parts.Length > 2) {
            errText := "Unable to load lesson plan.`n`nFile: " fileName "`nLine: " lineNum "`nEntry: " dispLine "`nReason: Too many fields (contains extra '|').`nExpected: Activity name|minutes"
            return false
        }
        
        actName := Trim(parts[1])
        durStr := Trim(parts[2])
        
        if (actName = "") {
            errText := "Unable to load lesson plan.`n`nFile: " fileName "`nLine: " lineNum "`nEntry: " dispLine "`nReason: Activity name cannot be empty.`nExpected: Activity name|minutes"
            return false
        }
        
        if (durStr = "") {
            errText := "Unable to load lesson plan.`n`nFile: " fileName "`nLine: " lineNum "`nEntry: " dispLine "`nReason: Duration cannot be empty.`nExpected: Activity name|minutes"
            return false
        }
        
        if (!RegExMatch(durStr, "^(?:\d+\.?\d*|\.\d+)$")) {
            errText := "Unable to load lesson plan.`n`nFile: " fileName "`nLine: " lineNum "`nEntry: " dispLine "`nReason: Duration must be a positive number of minutes.`nExpected: Activity name|minutes"
            return false
        }
        
        minVal := Number(durStr)
        sec := Round(minVal * 60)
        if (sec < 1) {
            errText := "Unable to load lesson plan.`n`nFile: " fileName "`nLine: " lineNum "`nEntry: " dispLine "`nReason: Duration must be at least 1 second (0.02 minutes).`nExpected: Activity name|minutes"
            return false
        }
        
        parsedLesson.Push({name: actName, sec: sec})
    }
    
    if (!parsedLesson.Length) {
        errText := "Unable to load lesson plan.`n`nFile: " fileName "`nReason: No valid activities found in file.`nExpected: At least one timed activity or reminder"
        return false
    }
    
    return true
}
LoadLesson(path) {
    global lesson, idx, paused, transitioning, warned, currentLessonPath, sessionEverStarted, lastStartSource
    global hud, reminderBg, reminderTxt, flashTimerRunning, titleTxt, timeTxt, nextTxt, rail, bottomRule

    if !ParseLessonFile(path, &newLesson, &errText) {
        MsgBox(errText, "i-Teacher Timer", "Icon! 0x1000")
        return false
    }

    ; Cancel old transition callbacks
    SetTimer(Advance, 0)
    transitioning := false

    ; Cancel pending warning reset and hide shortcut tooltip
    CancelWarningReset(true)
    HideShortcutTip()

    ; Stop old reminder flashing and hide overlay
    if (flashTimerRunning) {
        SetTimer(FlashReminder, 0)
        flashTimerRunning := false
    }
    if (reminderBg != "") {
        reminderBg.Visible := false
        reminderTxt.Visible := false
    }
    if (titleTxt != "") {
        titleTxt.Visible := true
        timeTxt.Visible := true
        nextTxt.Visible := true
        rail.Visible := true
        bottomRule.Visible := true
    }
    if (hud != "")
        hud.BackColor := "EDEDED"

    ; Assign validated lesson atomically
    lesson := newLesson
    currentLessonPath := path
    idx := 1
    paused := true
    warned := false
    sessionEverStarted := false
    lastStartSource := ""
    StartSection(false)
    return true
}
ShowHUD() {
    global hud, UI_W, UI_H, gx, gy
    x := gx = "" ? A_ScreenWidth-UI_W-18 : gx
    y := gy = "" ? 18 : gy
    hud.Show("x" x " y" y " w" UI_W " h" UI_H " NoActivate")
}
StartSection(run := true) {
    global lesson, idx, remain, duration, lastTick, paused, transitioning, warned, hud, reminderBg, reminderTxt, flashTimerRunning, sessionEverStarted, lastStartSource
    
    ; Cancel any pending warning-reset callback
    CancelWarningReset(true)

    ; Clear transitioning state early so F8 (TogglePause) isn't permanently blocked during reminders
    transitioning := false
    
    if (idx > lesson.Length) {
        Complete()
        return
    }
    ; If this section is a @reminder, trigger the reminder display instead of timer mode
    if (lesson[idx].HasProp("isReminder") && lesson[idx].isReminder) {
        ShowReminder()
        return
    }
    ; Ensure reminder state is fully cleaned up when entering a normal section
    if (flashTimerRunning) {
        SetTimer(FlashReminder, 0)
        flashTimerRunning := false
    }
    hud.BackColor := "EDEDED"
    reminderBg.Visible := false
    reminderTxt.Visible := false
    EnsureStandardControlsVisible()
    duration := lesson[idx].sec*1000, remain := duration, warned := false
    paused := !run, lastTick := A_TickCount
    if (run) {
        sessionEverStarted := true
        if (lastStartSource = "")
            lastStartSource := "manual"
    }
    UpdateHUD()
    
    ; Restart the Tick timer in case it was disabled by Complete()
    SetTimer(Tick, 200)
}
Tick() {
    global paused, transitioning, remain, lastTick, warned, lesson, idx
    
    ; --- Defense-in-Depth Fixes ---
    ; 1. Bounds Guard: Prevent out-of-bounds array access when lesson completes
    if (idx < 1 || idx > lesson.Length)
        return
        
    ; 2. State Guard: Abort early if paused or transitioning (Logical order fix)
    if (paused || transitioning)
        return
        
    ; 3. During a @reminder, pause all timer logic
    if (lesson[idx].HasProp("isReminder") && lesson[idx].isReminder)
        return
    now := A_TickCount, remain -= now-lastTick, lastTick := now
    if (!warned && remain <= 120000 && remain > 0) {
        warned := true
        Warning()
    }
    if (remain <= 0) {
        remain := 0
        UpdateHUD()
        EndSection()
    } else {
        UpdateHUD()
    }
}
UpdateHUD() {
    global lesson, idx, remain, duration, paused, titleTxt, timeTxt, nextTxt, rail, statusTxt, UI_Scale
    if (idx < 1 || idx > lesson.Length)
        return
    ; During a @reminder, do not render standard timer UI
    if (lesson[idx].HasProp("isReminder") && lesson[idx].isReminder)
        return
    seconds := Ceil(Max(0,remain)/1000)
    
    wScaled := Round(158 * UI_Scale)
    hScaled := Round(55 * UI_Scale)
    
    titleStr := StrUpper(lesson[idx].name)
    if (!titleTxt.HasProp("FullText") || titleTxt.FullText != titleStr) {
        finalText := ""
        maxS := Round(11 * UI_Scale)
        minS := Round(7 * UI_Scale)
        titleSize := GetOptimalFontSize(titleStr, wScaled, hScaled, maxS, minS, "bold", &finalText)
        titleTxt.SetFont("s" titleSize " bold", "Segoe UI")
        titleTxt.Value := finalText
        titleTxt.FullText := titleStr
        titleTxt.ScaledSize := titleSize
    }

    nextName := idx < lesson.Length ? lesson[idx+1].name : "Finish lesson"
    if (!nextTxt.HasProp("FullText") || nextTxt.FullText != nextName) {
        finalNext := ""
        maxS := Round(11 * UI_Scale)
        minS := Round(7 * UI_Scale)
        nextSize := GetOptimalFontSize(nextName, wScaled, hScaled, maxS, minS, "norm", &finalNext)
        nextTxt.SetFont("s" nextSize " norm", "Segoe UI")
        nextTxt.Value := finalNext
        nextTxt.FullText := nextName
        nextTxt.ScaledSize := nextSize
    }

    timeTxt.Value := Format("{:02}:{:02}", Floor(seconds/60), Mod(seconds,60))
    rail.Value := duration > 0 ? Max(0, Min(100, Round(remain/duration*100))) : 0
    statusTxt.Value := (paused ? "PAUSED" : "RUNNING") "  " idx "/" lesson.Length
}

GetOptimalFontSize(text, w, maxH, maxS, minS, fontOptions, &outText, &outH_val := 0) {
    outText := text
    size := maxS
    Loop {
        tempGui := Gui("-DPIScale")
        tempGui.SetFont("s" size " " fontOptions, "Segoe UI")
        
        ; 1. Check if any single word is wider than the allowed width 'w'
        widestLineTest := RegExReplace(outText, "[ \n\r]+", "`n")
        wordTxt := tempGui.AddText("", widestLineTest)
        wordTxt.GetPos(,, &wordW, &wordH)
        
        ; 2. Check if the wrapped text fits within the allowed height 'maxH'
        tempTxt := tempGui.AddText("w" w, outText)
        tempTxt.GetPos(,, &outW, &outH)
        tempGui.Destroy()
        
        if (wordW <= w && outH <= maxH) {
            outH_val := outH
            return size
        }
            
        if (size <= minS)
            break
        size--
    }
    
    ; If minimum size still exceeds bounds, gracefully truncate
    baseText := text
    Loop {
        baseText := SubStr(baseText, 1, -1)
        outText := baseText "..."
        tempGui := Gui("-DPIScale")
        tempGui.SetFont("s" minS " " fontOptions, "Segoe UI")
        
        widestLineTest := RegExReplace(outText, "[ \n\r]+", "`n")
        wordTxt := tempGui.AddText("", widestLineTest)
        wordTxt.GetPos(,, &wordW, &wordH)
        
        tempTxt := tempGui.AddText("w" w, outText)
        tempTxt.GetPos(,, &outW, &outH)
        tempGui.Destroy()
        
        if ((wordW <= w && outH <= maxH) || StrLen(baseText) < 2) {
            outH_val := outH
            return minS
        }
    }
}

ApplyScale() {
    global hud, infoHud, infoHudText, tipVisible, UI_Scale, UI_BaseW, UI_BaseH, UI_W, UI_H, ctrlBase, reminderBg, reminderTxt, lesson, idx, warningResetPending, timeTxt
    
    UI_W := Round(UI_BaseW * UI_Scale)
    UI_H := Round(UI_BaseH * UI_Scale)
    hud.Move(,, UI_W, UI_H)
    
    wasTipVisible := tipVisible
    infoHud.Destroy()
    infoHud := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x20 +Owner" hud.Hwnd)
    infoHud.BackColor := "EDEDED"
    infoHud.MarginX := Round(8 * UI_Scale), infoHud.MarginY := Round(8 * UI_Scale)
    infoHud.SetFont("s" Round(8 * UI_Scale) " norm", "Segoe UI")
    infoHudText := infoHud.AddText("c111827", "F8   Pause / Dismiss`nF9   Next section`nF10  Add 2 minutes`nF11  Remove 2 minutes`nCtrl+Plus/Minus  Scale UI")
    
    if (wasTipVisible) {
        ShowShortcutTipWindow()
        tipVisible := true
    } else {
        tipVisible := false
    }
    
    for ctrl, b in ctrlBase {
        if (b.HasProp("isReminderBg") && b.isReminderBg) {
            remH := Round(226 * UI_Scale)
            ctrl.Move(0, 0, UI_W, remH)
            continue
        }
        if (b.HasProp("isReminderTxt") && b.isReminderTxt) {
            remH := Round(226 * UI_Scale)
            ; If a reminder is currently displayed, recalculate font for new scale
            if (ctrl.Visible && idx >= 1 && idx <= lesson.Length && lesson[idx].HasProp("isReminder") && lesson[idx].isReminder) {
                reminderMsg := StrUpper(lesson[idx].name)
                finalReminder := ""
                maxS := Round(24 * UI_Scale)
                minS := Round(12 * UI_Scale)
                padding := Round(16 * UI_Scale)
                textW := UI_W - padding * 2
                textH := remH - padding
                finalH := 0
                reminderSize := GetOptimalFontSize(reminderMsg, textW, textH, maxS, minS, "bold", &finalReminder, &finalH)
                ctrl.SetFont("s" reminderSize " bold cFFFFFF", "Segoe UI")
                ctrl.Value := finalReminder
                yOff := (remH - finalH) / 2
                ctrl.Move(padding, yOff, textW, finalH)
            }
            continue
        }
        nx := Round(b.x * UI_Scale), ny := Round(b.y * UI_Scale), nw := Round(b.w * UI_Scale), nh := Round(b.h * UI_Scale)
        ctrl.Move(nx, ny, nw, nh)
        if b.isText {
            ; Check if it has a dynamic scaled size (titleTxt, nextTxt)
            if (ctrl.HasProp("ScaledSize")) {
                ctrl.FullText := ""
            } else {
                nfs := Round(b.fs * UI_Scale)
                if (ctrl = timeTxt && warningResetPending)
                    ctrl.SetFont("s" nfs " bold cB45309", b.ff)
                else
                    ctrl.SetFont("s" nfs " " b.fo, b.ff)
            }
        }
    }
    UpdateHUD()
}

ToggleShortcutTip(*) {
    global tipVisible
    if tipVisible {
        HideShortcutTip()
        return
    }
    
    ; Cancel any existing auto-hide timer before scheduling a new one
    SetTimer(AutoHideShortcutTip, 0)
    
    ShowShortcutTipWindow()
    tipVisible := true
    SetTimer(AutoHideShortcutTip, -6000)
}

ShowShortcutTipWindow() {
    global hud, infoHud, UI_Scale
    infoHud.Show("Hide")
    hud.GetPos(&hx, &hy, &hw, &hh)
    infoHud.GetPos(,, &iw, &ih)
    ix := hx - iw - Round(4 * UI_Scale)
    iy := hy + hh - ih
    infoHud.Show("x" ix " y" iy " NoActivate")
}

HideShortcutTip(cancelTimer := true) {
    global tipVisible, infoHud
    if (cancelTimer)
        SetTimer(AutoHideShortcutTip, 0)
    infoHud.Hide()
    tipVisible := false
}

AutoHideShortcutTip() {
    HideShortcutTip(false)
}
; =====================================================================
;  Scheduled Auto-Start Engine & Session Control (ITT-V47-FEAT01)
; =====================================================================

ValidateSchedule(schedList, &validSched, &diagList) {
    validSched := []
    diagList := []
    seenTimes := Map()
    
    if (!IsObject(schedList)) {
        diagList.Push("AutoStartSchedule is not an array.")
        return
    }
    
    for item in schedList {
        if (!IsObject(item) || !item.HasProp("block") || !item.HasProp("time")) {
            diagList.Push("Invalid entry format (missing block or time).")
            continue
        }
        bName := String(item.block)
        tStr := Trim(String(item.time))
        
        if (StrLen(tStr) != 4) {
            diagList.Push("Ignored " bName ": time '" tStr "' must be exactly 4 digits (HHmm).")
            continue
        }
        if (!RegExMatch(tStr, "^\d{4}$")) {
            diagList.Push("Ignored " bName ": time '" tStr "' must contain only digits (HHmm).")
            continue
        }
        hh := Integer(SubStr(tStr, 1, 2))
        mm := Integer(SubStr(tStr, 3, 2))
        if (hh < 0 || hh > 23) {
            diagList.Push("Ignored " bName ": hour " hh " out of range (00-23).")
            continue
        }
        if (mm < 0 || mm > 59) {
            diagList.Push("Ignored " bName ": minute " mm " out of range (00-59).")
            continue
        }
        if (seenTimes.Has(tStr)) {
            diagList.Push("Ignored " bName ": duplicate schedule time '" tStr "' (already assigned to " seenTimes[tStr] ").")
            continue
        }
        
        seenTimes[tStr] := bName
        validSched.Push({block: bName, time: tStr})
    }
}

GetValidatedSchedule() {
    global AutoStartSchedule
    ValidateSchedule(AutoStartSchedule, &validSched, &diagList)
    return validSched
}

GetSchedulerLocalTime(&outDate, &outTime) {
    global customTimeProvider
    if (customTimeProvider != "" && HasMethod(customTimeProvider)) {
        customTimeProvider(&outDate, &outTime)
        return
    }
    outDate := FormatTime(, "yyyyMMdd")
    outTime := FormatTime(, "HHmm")
}

StartLessonSession(source := "manual") {
    global paused, transitioning, lastTick, lesson, idx, sessionEverStarted, lastStartSource
    if transitioning
        return false
    if (idx < 1 || idx > lesson.Length)
        return false
    if (lesson[idx].HasProp("isReminder") && lesson[idx].isReminder)
        return false
    if (!paused)
        return false
    
    sessionEverStarted := true
    lastStartSource := source
    paused := false
    lastTick := A_TickCount
    HideShortcutTip()
    UpdateHUD()
    return true
}

CheckScheduledAutoStart() {
    global AutoStartSchedule, autoStartTriggeredToday, schedulerDateKey, schedulerInProgress
    global sessionEverStarted, paused, transitioning, lesson, idx
    
    if (schedulerInProgress)
        return
        
    ; Read local date and time
    GetSchedulerLocalTime(&localDate, &localTime)
    
    ; Refresh daily trigger state if local date changed (date rollover at midnight)
    if (schedulerDateKey != localDate) {
        schedulerDateKey := localDate
        autoStartTriggeredToday := Map()
    }
    
    ; Search configured schedule entries for matching HHmm
    schedList := GetValidatedSchedule()
    matchedEntry := ""
    for entry in schedList {
        if (entry.time = localTime) {
            matchedEntry := entry
            break
        }
    }
    if (matchedEntry = "")
        return
        
    ; Build daily block key: YYYYMMDD|HHmm
    dailyKey := localDate "|" matchedEntry.time
    
    ; Return without action if block was already triggered today
    if (autoStartTriggeredToday.Has(dailyKey))
        return
        
    ; Evaluate eligibility
    if (sessionEverStarted || !paused || transitioning)
        return
    if (idx < 1 || idx > lesson.Length)
        return
    if (lesson[idx].HasProp("isReminder") && lesson[idx].isReminder)
        return
        
    ; Attempt start with re-entrancy lock
    schedulerInProgress := true
    try {
        if (!sessionEverStarted && paused && !transitioning && idx >= 1 && idx <= lesson.Length && (!lesson[idx].HasProp("isReminder") || !lesson[idx].isReminder)) {
            if StartLessonSession("scheduled:" matchedEntry.block) {
                autoStartTriggeredToday[dailyKey] := true
            }
        }
    } finally {
        schedulerInProgress := false
    }
}

TogglePause() {
    global paused, transitioning, lastTick, lesson, idx
    if transitioning
        return
    if (idx < 1 || idx > lesson.Length)
        return
    ; F8 dismisses @reminder — no timer to pause
    if (lesson[idx].HasProp("isReminder") && lesson[idx].isReminder) {
        DismissReminder()
        return
    }
    if (paused) {
        StartLessonSession("manual")
    } else {
        paused := true
        HideShortcutTip()
        UpdateHUD()
    }
}
NextSection() {
    global idx, lesson, transitioning
    HideShortcutTip()
    if (idx < 1 || idx > lesson.Length)
        return
    ; F9 is disabled during @reminder — use F8 to dismiss
    if (lesson[idx].HasProp("isReminder") && lesson[idx].isReminder)
        return
    if transitioning {
        SetTimer(Advance,0)
        transitioning := false
    }
    idx += 1
    if idx > lesson.Length
        Complete()
    else
        StartSection(true)
}
Adjust(seconds) {
    global remain, duration, lesson, idx
    if (idx < 1 || idx > lesson.Length)
        return
    ; Disable time adjustment during @reminder — no timer to adjust
    if (lesson[idx].HasProp("isReminder") && lesson[idx].isReminder)
        return
    remain := Max(0,remain+seconds*1000), duration := Max(1000,duration+seconds*1000)
    UpdateHUD()
}
Warning() {
    global timeTxt, UI_Scale, warningResetPending
    CancelWarningReset(false)
    fs := Round(33 * UI_Scale)
    timeTxt.SetFont("s" fs " bold cB45309")
    try SoundPlay("*64")
    warningResetPending := true
    SetTimer(ResetWarningFont, -900)
}

ResetWarningFont() {
    global timeTxt, UI_Scale, warningResetPending, lesson, idx
    if (!warningResetPending)
        return
    warningResetPending := false
    if (idx >= 1 && idx <= lesson.Length) {
        if (lesson[idx].HasProp("isReminder") && lesson[idx].isReminder)
            return
        fs := Round(33 * UI_Scale)
        timeTxt.SetFont("s" fs " bold c0F172A")
    }
}

CancelWarningReset(restoreNormal := false) {
    global timeTxt, UI_Scale, warningResetPending, lesson, idx
    SetTimer(ResetWarningFont, 0)
    wasPending := warningResetPending
    warningResetPending := false
    if (restoreNormal && wasPending) {
        if (idx >= 1 && idx <= lesson.Length) {
            if (!lesson[idx].HasProp("isReminder") || !lesson[idx].isReminder) {
                fs := Round(33 * UI_Scale)
                timeTxt.SetFont("s" fs " bold c0F172A")
            }
        }
    }
}

EndSection() {
    global transitioning, paused, hud
    if transitioning
        return
    CancelWarningReset(true)
    transitioning := true, paused := true, hud.BackColor := "BFDBFE"
    try SoundPlay("*48")
    SetTimer(Advance,-1800)
}
Advance() {
    global idx, hud
    hud.BackColor := "EDEDED", idx += 1
    StartSection(true)
}
Finish() {
    if MsgBox("End this lesson?", "i-Teacher Timer", "YesNo Icon?") = "Yes"
        Complete()
}
Complete() {
    global paused, titleTxt, timeTxt, nextTxt, rail, statusTxt, hud, UI_Scale, flashTimerRunning, reminderBg, reminderTxt, transitioning
    
    ; Cancel warning reset and hide shortcut tooltip
    CancelWarningReset(false)
    HideShortcutTip()

    ; --- Stop main timer to prevent background execution (Fix 3) ---
    SetTimer(Tick, 0)
    SetTimer(Advance, 0)
    transitioning := false
    
    ; Clean up any active flash timer from a @reminder
    if (flashTimerRunning) {
        SetTimer(FlashReminder, 0)
        flashTimerRunning := false
    }
    reminderBg.Visible := false
    reminderTxt.Visible := false
    EnsureStandardControlsVisible()
    paused := true
    hud.BackColor := "D1FAE5"
    fsTitle := Round(11 * UI_Scale)
    titleTxt.SetFont("s" fsTitle " bold", "Segoe UI")
    titleTxt.Value := "LESSON`nCOMPLETE"
    titleTxt.FullText := "LESSON`nCOMPLETE"
    titleTxt.ScaledSize := fsTitle
    
    fsTime := Round(28 * UI_Scale)
    timeTxt.SetFont("s" fsTime " bold", "Segoe UI")
    timeTxt.Value := "DONE"
    
    fsNext := Round(11 * UI_Scale)
    nextTxt.SetFont("s" fsNext " norm", "Segoe UI")
    nextTxt.Value := "Great work!"
    nextTxt.FullText := "Great work!"
    nextTxt.ScaledSize := fsNext
    
    rail.Value := 100
    statusTxt.Value := "COMPLETE"
}
ToggleHUD() {
    global visible, hud
    visible := !visible
    if visible
        ShowHUD()
    else {
        HideShortcutTip()
        hud.Hide()
    }
}
ToggleClicks() {
    global clickThrough, hud
    targetState := !clickThrough
    hwnd := hud.Hwnd
    winTitle := "ahk_id " hwnd

    if targetState {
        try {
            WinSetTransparent(255, winTitle)
            WinSetExStyle("+0x20", winTitle)

            ; Verify both required bits are present before committing state.
            exStyle := WinGetExStyle(winTitle)
            if ((exStyle & 0x80020) != 0x80020)
                throw Error("Click-through style verification failed.")

            clickThrough := true
        } catch {
            ; Roll back all partially applied state.
            try WinSetExStyle("-0x20", winTitle)
            try WinSetTransparent("Off", winTitle)
            clickThrough := false
        }
    } else {
        try {
            WinSetExStyle("-0x20", winTitle)
            WinSetTransparent("Off", winTitle)

            exStyle := WinGetExStyle(winTitle)
            if ((exStyle & 0x80020) != 0)
                throw Error("Normal style restoration failed.")

            clickThrough := false
        } catch {
            ; Attempt one final safe restore to normal mode.
            try WinSetExStyle("-0x20", winTitle)
            try WinSetTransparent("Off", winTitle)
            clickThrough := false
        }
    }
}
OpenLesson() {
    global hud, gx, gy
    WinGetPos(&gx, &gy, , , "ahk_id " hud.Hwnd)
    startDir := GetLessonDir()
    path := FileSelect(3, startDir, "Choose lesson", "Lesson plans (*.txt)")
    if path {
        if LoadLesson(path) {
            hud.BackColor := "EDEDED"
            ShowHUD()
        }
    }
}
DragHUD(wParam,lParam,msg,hwnd) {
    global hud, clickThrough
    if (hwnd = hud.Hwnd) {
        if (clickThrough)
            return -1 ; HTTRANSPARENT: explicit defense-in-depth for Win32 hit-testing
        HideShortcutTip()
        return 2 ; HTCAPTION: enable window dragging
    }
}

; =====================================================================
;  @reminder: Feature — Full-screen alert display with red flashing
; =====================================================================

ShowReminder() {
    global lesson, idx, reminderBg, reminderTxt, hud, titleTxt, timeTxt, nextTxt, rail, bottomRule, statusTxt, paused, flashTimerRunning, flashState, UI_Scale, UI_W, UI_H
    
    ; Cancel any pending warning reset before displaying reminder overlay
    CancelWarningReset(true)
    
    paused := true
    
    ; Hide standard timer elements (keep infoTxt, closeTxt, statusTxt visible)
    titleTxt.Visible := false
    timeTxt.Visible := false
    nextTxt.Visible := false
    rail.Visible := false
    bottomRule.Visible := false
    
    ; Show status as REMINDER
    statusTxt.Value := "REMINDER  " idx "/" lesson.Length
    
    ; Size the reminder text to fill the area above the footer using dynamic font scaling
    reminderMsg := StrUpper(lesson[idx].name)
    finalReminder := ""
    maxS := Round(24 * UI_Scale)
    minS := Round(12 * UI_Scale)
    padding := Round(16 * UI_Scale)
    textW := UI_W - padding * 2
    remH := Round(226 * UI_Scale)
    textH := remH - padding  ; stop above footer
    
    finalH := 0
    reminderSize := GetOptimalFontSize(reminderMsg, textW, textH, maxS, minS, "bold", &finalReminder, &finalH)
    reminderTxt.SetFont("s" reminderSize " bold cFFFFFF", "Segoe UI")
    reminderTxt.Value := finalReminder
    
    yOff := (remH - finalH) / 2
    reminderTxt.Move(padding, yOff, textW, finalH)
    
    reminderBg.Opt("BackgroundDC2626")
    reminderBg.Move(0, 0, UI_W, remH)
    
    reminderBg.Visible := true
    reminderTxt.Visible := true
    reminderTxt.Redraw()
    
    ; Start flashing effect (using reminderBg, NOT hud.BackColor)
    flashState := 0
    flashTimerRunning := true
    SetTimer(FlashReminder, 500)
    
    try SoundPlay("*64")
}

DismissReminder() {
    global flashTimerRunning, idx, hud, reminderBg, reminderTxt, lesson
    ; Stop flashing and restore UI, then advance to next section
    if (flashTimerRunning) {
        SetTimer(FlashReminder, 0)
        flashTimerRunning := false
    }
    reminderBg.Visible := false
    reminderTxt.Visible := false
    EnsureStandardControlsVisible()
    idx += 1
    if (idx > lesson.Length)
        Complete()
    else
        StartSection(true)
}

FlashReminder() {
    global reminderBg, flashState, reminderTxt
    ; Toggle reminderBg between red and light red for attention-grabbing effect
    flashState := !flashState
    if (flashState)
        reminderBg.Opt("BackgroundFEE2E2")
    else
        reminderBg.Opt("BackgroundDC2626")
    
    ; Changing Progress options causes it to paint over transparent text controls.
    ; Force the text control to redraw itself on top.
    reminderTxt.Redraw()
}

EnsureStandardControlsVisible() {
    global titleTxt, timeTxt, nextTxt, rail, bottomRule
    titleTxt.Visible := true
    timeTxt.Visible := true
    nextTxt.Visible := true
    rail.Visible := true
    bottomRule.Visible := true
}
