# ParticleMan: Writing UI Programs

How to write a program with a window: labels, buttons, sliders and the like, drawn by ThinServer on your computer. Part of [Road to ParticleMan](../road_to_particleman.md). For programs in general, read [Standard Programs](programs.md) first.

Every example here was built and run, with ThinServer drawing its window.

## How it works

* Your program runs on a worker core. It **describes** its window with the `ui` package (`lib/particleman/ui`), and ThinServer draws it.
* A window has one or more **tabs**. Each tab has a list of **elements**: a label, a button, a slider.
* You give each element an **id**, a number of your choice. You use the id to change the element later, and an **event** names it when the person clicks it or changes it.
* The window opens by itself at the first `ui` call. It is titled with the program's name.

A program has two parts: it describes the window once, then it answers events until it ends.

## A first program

`clicks` counts how often its button is clicked.

```c
// clicks: counts how often its button is clicked
package main;

import "github.com/jockm/Particle/lib/particleman/particleman";
import "github.com/jockm/Particle/lib/particleman/ui";

// The tab, and its elements from top to bottom
const u32 Main = 1;
const u32 Count = 10;
const u32 Click = 20;
const u32 Quit = 30;

u32 clicks = 0;
string line[64];

// Adds number `v` to the end of `s`
void appendNum(string s[], u32 v) {
    if (v >= 10) appendNum(s, v / 10);
    string digit[2];
    digit[0] = '0' + v % 10;
    s.concat(digit);
}

void showCount() {
    line = "clicks: ";
    appendNum(line, clicks);
    ui.setText(Count, line);
}

u32 main() {
    // 1. Describe the window
    ui.tab(Main, "Clicks");
    ui.label(Count, "clicks: 0");
    ui.button(Click, "Click me");
    ui.button(Quit, "Quit");
    if (ui.show() != 0) {
        particleman.print("clicks: no window (it needs ThinServer)\n");
        return 1;
    }

    // 2. Answer its events
    ui.Event e;
    while (ui.next(e) == 0) {
        if (e.kind != ui.Click) continue;
        switch (e.elem) {
            case Click:
                clicks++;
                showCount();
            case Quit:
                ui.close();
                return 0;
        }
    }
    return 0;           // Ctrl-C, or the window was closed
}
```

What to notice:

* **`ui.tab` starts a new list.** `ui.label` and `ui.button` add to it. Nothing is sent to the window until **`ui.show()`**.
* **Check what `ui.show()` returns.** It isn't 0 when there is no window, for example because ThinServer isn't there.
* **`ui.next(e)` waits for an event** and returns 0. It returns something else when the program is asked to stop, so the loop ends by itself.
* **`ui.setText` changes one element.** You don't send the list again.
* **Call `ui.close()` before you end at your own Quit.** Without it the window stays open after the program, so that its last contents can be read. When Ctrl-C or `kill` stops the program, ParticleMan closes the window itself.

## Building it

Put the source in a folder of its own, with the same name:

```
apps/particleman/prog/clicks/clicks.act
```

It is then a standard program: `make particleman-sim THINSRV=<path to thinsrv>` builds it, puts it in `/boot/prog`, and boots ParticleMan in the simulator. (To keep a program out of the checkout, see [Adding files to the boot tree](programs.md#adding-files-to-the-boot-tree).) A program that stays also gets a page in the manual, `apps/particleman/doc/clicks.rof`.

## Starting and stopping it

At the shell:

| Type | What happens |
|---|---|
| `clicks` | It runs. The shell waits until it ends. Ctrl-C stops it, and its window closes |
| `& clicks` | It runs beside the shell, which gives its process id, such as `[2]` |
| `kill 2` | It is asked to stop, and its window closes |

Closing its window stops it too, and so does Ctrl-C in the window's own terminal, which the **80x25 Console** button opens. Other keys typed at the console don't reach a program that has a window. Its terminal also shows what the program writes with `particleman.print`.

## Where elements go

* **ThinServer draws a tab's elements from top to bottom, in the order of their ids.** The order you add them in doesn't matter. So number them from top to bottom, and leave gaps (10, 20, 30) for elements you add later.
* **Tabs are in the order of their ids too.** Use 1 for the first one: ThinServer makes a tab 1 itself, called "Main", and `ui.tab(1, ...)` gives it your title. If you don't use it, it stays there, empty.
* **Each element gets a line of its own.** `ui.hint` (`Auto`, `NewRow`, `FullWidth`, `Compact`), `ui.tabLayout` and a group's columns are sent to ThinServer, but it doesn't act on them yet. Your program should look right without them. ([We asked for this](../Proposals/Completed/ThinServerWindowLayout.md), and for the order of the list in place of the ids'. ThinServer 0.2.0 has both; this section describes the versions before it.)

## The elements

| Call | What it shows | Its events |
|---|---|---|
| `label(id, text)` | A line of text | |
| `button(id, text)` | A button | `Click` |
| `toggle(id, text, on)` | A box to tick | `Change`: `e.value` is 1 when ticked, 0 when not |
| `choice(id, text, index, selected)` | One option of several (below) | `Change`: `e.value` is its `index` |
| `slider(id, min, max, value)` | A slider, with its number | `Change`: `e.value` is where it is now |
| `gauge(id, min, max, value)` | A bar that shows how far `value` is from `min` to `max` | |
| `input(id, text, maxLen)` | A line to type in | `Change` at every key, `Submit` at Enter: `e.text` is the whole line |
| `log(id, text, maxBytes)` | Lines of text that scroll | |
| `divider(id)` | A line across the window | |
| `groupBegin(id, title, columns)`, `groupEnd(id)` | A heading in a box. ThinServer doesn't draw a box round the elements between them yet | |

* A slider's and a gauge's `min` and `max` are at most 65,535, and so is a slider's value.
* `maxLen` and `maxBytes` can be 0, for ThinServer's own limit.
* Give a log 0 for `maxBytes`. ThinServer uses another number as the log's greatest height in pixels too.
* To write a name on a slider or a gauge, call `ui.setText(id, "level")` after `ui.show()`.

### Choices

Each option of a choice is an element of its own, with its own id. `index` says which option it is, and `selected` which one is chosen. When the person picks another option, ThinServer marks the new one but doesn't clear the old one. Your program does that: it gives **every** option the new value.

```c
void setSize(u32 which) {
    size = which;
    for (u32 i : 0..3) {
        ui.setValue(Small + i, size);
    }
}
```

## Events

`ui.next(e)` waits for an event. `ui.poll(e)` doesn't: when there is none, `e.kind` is 0.

| `e.kind` | When | Also in `e` |
|---|---|---|
| `ui.Click` | A button was clicked | `e.elem` |
| `ui.Change` | A toggle, a choice, a slider or an input was changed | `e.elem`, `e.value` or `e.text` |
| `ui.Submit` | Enter was pressed in an input | `e.elem`, `e.text` |
| `ui.TabSelected` | The person chose another tab | `e.tab` |

* **Look at both `e.kind` and `e.elem`.** Ids are only unique within a tab, so with several tabs look at `e.tab` too, or use different ids everywhere.
* **Take events as they come.** The window keeps at most 4 for the program, and drops the oldest after that. A slider being moved and a line being typed make many. For a line of text, answer `Submit` and leave `Change` alone.
* **Closing the window** isn't an event: the system asks the program to stop, and `next` or `poll` returns `abi.PmErrInterrupted`.

## Changing elements

These act on the **current tab**: the last one `ui.tab` made or `ui.use` named.

| Call | What it changes |
|---|---|
| `setText(id, text)` | The text of any element |
| `setValue(id, value)` | A toggle (0 or 1), a slider, a gauge, or a choice's `selected` |
| `setRange(id, min, max)` | A slider's or a gauge's range |
| `setFlags(id, flags)` | `ui.Disabled` (grey, and it can't be used), `ui.Hidden`, or 0 for neither. `ui.ReadOnly` and `ui.Highlight` are sent too, but ThinServer doesn't show them yet |
| `logAppend(id, text)`, `logClear(id)` | A log: one more line, or empty |
| `remove(id)`, `clear()` | Take out one element, or all of the tab's |
| `use(tab)` | Which tab is current. It also shows that tab to the person |
| `closeTab(tab)` | Takes out a tab |

To change many elements at once, start again with `ui.tab`, add them all, and call `ui.show()`: the new list replaces the old one.

## A window that changes by itself

Use `ui.poll`, and sleep between looks. The program stays quick to answer, and its core doesn't spin.

```c
// ticks: a window that changes by itself
package main;

import "github.com/jockm/Particle/lib/particleman/particleman";
import "github.com/jockm/Particle/lib/particleman/ui";

const u32 Main = 1;
const u32 Bar = 10;
const u32 Quit = 20;

u32 main() {
    ui.tab(Main, "Ticks");
    ui.gauge(Bar, 0, 20, 0);
    ui.button(Quit, "Quit");
    if (ui.show() != 0) return 1;

    u32 n = 0;
    ui.Event e;
    while (ui.poll(e) == 0) {
        if (e.kind == ui.Click && e.elem == Quit) {
            ui.close();
            return 0;
        }
        if (e.kind != 0) continue;              // another event may wait
        n = (n + 1) % 21;
        ui.setValue(Bar, n);
        if (particleman.sleep(200) != 0) break; // Ctrl-C ends the wait
    }
    return 0;
}
```

`particleman.sleep` can take up to 100 ms longer than you ask. For work that takes long, do it in small parts and call `ui.poll` between them.

## Every element, in two tabs

![The window of parts: a label, the heading How, a ticked box, three options, a slider at 70, a gauge, a line to type in, a divider, and two buttons](ui_programs_parts.png)

```c
// parts: every kind of element, in two tabs
package main;

import "github.com/jockm/Particle/lib/particleman/particleman";
import "github.com/jockm/Particle/lib/particleman/ui";

const u32 Settings = 1;
const u32 Messages = 2;

const u32 Title = 10;
const u32 Group = 20;
const u32 Fast = 30;
const u32 Small = 40;               // the options: Small + 0, 1, 2
const u32 GroupEnd = 50;
const u32 Level = 60;
const u32 Bar = 70;
const u32 Name = 80;
const u32 Rule = 90;
const u32 Reset = 100;
const u32 Quit = 110;

const u32 Lines = 10;

u32 size = 0;
string line[140];

void note(string text) {
    ui.use(Messages);
    ui.logAppend(Lines, text);
    ui.use(Settings);
}

void setSize(u32 which) {
    size = which;
    for (u32 i : 0..3) {
        ui.setValue(Small + i, size);
    }
}

u32 main() {
    ui.tab(Settings, "Settings");
    ui.label(Title, "Choose, then look at Messages");
    ui.groupBegin(Group, "How", 1);
    ui.toggle(Fast, "Fast", false);
    ui.choice(Small + 0, "Small", 0, size);
    ui.choice(Small + 1, "Medium", 1, size);
    ui.choice(Small + 2, "Large", 2, size);
    ui.groupEnd(GroupEnd);
    ui.slider(Level, 0, 100, 25);
    ui.gauge(Bar, 0, 100, 25);
    ui.input(Name, "", 32);
    ui.divider(Rule);
    ui.button(Reset, "Reset");
    ui.button(Quit, "Quit");
    if (ui.show() != 0) {
        particleman.print("parts: no window (it needs ThinServer)\n");
        return 1;
    }
    ui.setText(Level, "level");
    ui.setText(Bar, "how full");
    ui.setFlags(Reset, ui.Disabled);

    ui.tab(Messages, "Messages");
    ui.log(Lines, "ready", 0);
    ui.show();
    ui.use(Settings);

    ui.Event e;
    while (ui.next(e) == 0) {
        if (e.kind == ui.Change && e.elem == Fast) {
            if (e.value != 0) note("fast"); else note("not fast");
        }
        if (e.kind == ui.Change && e.elem >= Small && e.elem < Small + 3) {
            setSize(e.value);
            note("another size");
        }
        if (e.kind == ui.Change && e.elem == Level) {
            ui.setValue(Bar, e.value);
            ui.setFlags(Reset, 0);
        }
        if (e.kind == ui.Submit && e.elem == Name) {
            line = "hello, ";
            line.concat(e.text);
            note(line);
        }
        if (e.kind == ui.Click && e.elem == Reset) {
            ui.setValue(Level, 25);
            ui.setValue(Bar, 25);
            ui.setFlags(Reset, ui.Disabled);
        }
        if (e.kind == ui.Click && e.elem == Quit) {
            ui.close();
            return 0;
        }
    }
    return 0;
}
```

`note` shows the Messages tab for a moment, because `ui.use` does. In a program where that matters, keep the log in the same tab.

## Limits

* A list holds at most 32 elements, and 1,024 bytes in all. An element takes 18 bytes, and its text (rounded up to an even number). Past that, `ui.show()` returns `abi.PmErrBadArgument`.
* A text is at most 128 bytes. A longer one is cut.
* A program has one window.

## When something is wrong

| What you see | Why |
|---|---|
| No window, and `ui.show()` isn't 0 | ThinServer isn't there, or the list is too big |
| An element is in the wrong place | Elements are drawn in the order of their ids |
| An element is missing | Two elements in the tab have the same id: the last one wins |
| A change doesn't show | The id is wrong, or another tab is current. ThinServer doesn't report a wrong id |
| Two options are marked | The program didn't give every option the new value |
| Some clicks are lost | The program was busy, and more than 4 events came |
| The window stays after the program | It ended by itself, without `ui.close()` |

## Where to look next

* **`counter`** (`apps/particleman/prog/counter`): most of the elements, in one tab.
* **`uimon`**: a window that follows the system, by itself or at a button.
* **`uimand`**: a picture made of labels, and work that takes a while.
* **`make test-particleman-window THINSRV=...`** tests these three: `window_test.py` in `apps/particleman/shell` plays the person at the window. A UI program of yours can be tested the same way.
* [network.md, 10.3](network.md#103-sessions): how windows work underneath.
