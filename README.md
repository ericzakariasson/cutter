# Cutter

A macOS menu bar app that moves and resizes the focused window with global keyboard shortcuts. Other shortcuts show your most recent screenshots, open the emoji picker, and bring up what you copied lately. Two more actions, without a shortcut until you give them one, copy the text in a part of the screen and capture a part of it straight into Markup. Cutter can also keep menu bar icons out of the way behind a divider.

![Animation of Cutter's default shortcuts. On two displays, one above the other, a window takes the left half of the lower display with ⌃⌘←, the right half with ⌃⌘→ and the whole visible area with ⌃⌘↩, then moves to the display above with ⌃⌘↑ and back down with ⌃⌘↓.](docs/demo.gif)

The animation is drawn by `./scripts/make-demo.sh` from the app's own placement code and default shortcuts.

| Action | Default shortcut |
| --- | --- |
| Maximize (fills the screen below the menu bar and above the Dock; not native full screen) | ⌃⌘↩ |
| Left Half | ⌃⌘← |
| Right Half | ⌃⌘→ |
| Move to Previous Display | ⌃⌘↑ |
| Move to Next Display | ⌃⌘↓ |
| Top Half, Bottom Half | none |
| Top Left, Top Right, Bottom Left, Bottom Right | none |
| Toggle Full Screen (native) | none |
| Show Recent Screenshots | ⌃⌘S |
| Emoji Search (semantic emoji bar, local and instant) | ⌃⌘E |
| Show Clipboard History (what you copied lately, to paste again) | ⌃⌘V |
| Copy Text from Screen Region (select a part of the screen; the text in it is copied) | none |
| Capture and Mark Up (select a part of the screen; it is saved as a screenshot and opens in Markup) | none |
| Toggle Hidden Menu Bar Icons (shows the icons kept left of Cutter's divider in the menu bar, or hides them again) | none |

Every shortcut can be changed or removed in the settings window. With several displays, a placement applies to the display the window is on.

Cutter is set not to animate, with one exception: the list of hidden menu bar icons, which comes and goes with a short motion of its own, described under Menu bar cleanup. Cutter's panels, that list among them, the Markup picture window and the Settings window are told to appear and close without the system's fade or scale. The selection is moved, and the list scrolled to it, without easing. Animation is switched off for changes inside the panels and Settings, and there is no spinner. This is what the code asks for; it has not been checked frame by frame on a screen. What macOS animates itself is left alone: its menus, the Markup editor, the emoji picker, the About panel, the system's own controls in Settings, system prompts such as the one for Accessibility, and the glass the panels are made of.

macOS draws the shortcut glyphs in Cutter's menu, and on macOS 26 it draws arrow keys as filled triangles, so the menu shows ⌃⌘◀ where Settings shows ⌃⌘←.

## Moving between displays

Move to Previous Display and Move to Next Display send the focused window to another display. Pressing one repeatedly cycles through all displays and wraps around at the ends; with one display they do nothing.

- **Order.** The displays are ordered as they are arranged in System Settings > Displays: rows from top to bottom, and left to right within a row. With one display above another, ⌃⌘↑ goes to the upper one and ⌃⌘↓ to the lower one. With displays side by side, ⌃⌘↑ goes left and ⌃⌘↓ goes right. With two displays, either shortcut swaps.
- **Size and position.** The window keeps its place within the visible area: a maximized window stays maximized, a left half stays a left half, and any other window covers the same fraction of the new display at the same relative position, so it grows or shrinks with the display. It always ends up fully inside the visible area.

## Recent screenshots

⌃⌘S, or Show Recent Screenshots in the menu, opens a panel with your newest screenshots and screen recordings as thumbnails, newest first. The same shortcut closes it again, as do Escape and a click anywhere else.

| In the panel | Keyboard | Mouse |
| --- | --- | --- |
| Choose a screenshot | Arrow keys, Home, End | Click |
| See it at full size | Space; Space or Esc goes back | Click the picture to go back |
| Draw on it or crop it | ⌘E | Double-click, the Markup button, or right-click > Markup |
| Open it in its app | ↩ | The Open button, or right-click > Open |
| Copy it to the clipboard | ⌘C | The Copy button, or right-click > Copy |
| Copy the text in it | ⌘T | The Copy Text button, or right-click > Copy Text |
| Move it to the Trash | ⌘⌫ | Right-click > Move to Trash |
| Show it in Finder | ⌘↩ or ⌘R | The Show in Finder button, or right-click |
| Use it in another app | | Drag the thumbnail there |

The panel has the keyboard while it is open and gives it back when it closes. It closes after opening, copying or showing a screenshot in Finder, after a thumbnail has been dragged out, and whenever your attention goes elsewhere: a click outside it, another app coming forward, or anything else taking the keyboard. It makes way for Markup and comes back when the editing is over. A copied screenshot pastes as a picture where pictures go and as a file in Finder; a copied recording pastes as a file.

**Markup.** Double-clicking a screenshot opens it in macOS's own Markup editor, the one behind the screenshot thumbnail, Quick Look and Mail: pen, shapes, arrows, text and crop. Cutter shows the screenshot in a window and Markup opens on it. Done saves the edited picture over the screenshot file, as macOS does when you mark up a screenshot from its thumbnail: same name, same format, same place in the list. There is no copy of the original, so keep one yourself if you may want it back. Cancel leaves the file as it was. Either way the panel comes back afterwards with that screenshot selected, so an edit ends where it began. The window also has an Open in Preview button, where the same tools are in the Markup toolbar. A screen recording cannot be drawn on; double-clicking it opens it in its app, where it can be trimmed.

**Done and copy.** Done and Cancel are the Markup editor's own buttons, and Cutter cannot add one beside them. Hold ⇧ while choosing Done instead: the edit is saved, the saved picture is copied, and the panel does not come back, so the app you came from is ready for a paste. The title bar of the picture window says so. That window also has a Done & Copy button (⌘↩), which copies the picture as the file has it and closes; it is for when the editor is not up, and while the editor is up it copies nothing and says to use Done. When an edit cannot be saved, or the editor does not open, the window stays and says so in a line above its buttons; the file is left as it was.

**Full size.** Space shows the selected screenshot in place of the grid, at its own size or as large as the panel has room for, with no animation asked for. A recording shows as its first frame with its length; it does not play there. The arrows move to the next one, and ⌘E, ↩, ⌘C, ⌘T and ⌘⌫ act on what is shown. Space or Esc goes back to the grid with the same screenshot selected; Esc closes the panel only from the grid. A screenshot is shown at half its pixel size on a Retina display, which is its size on the screen it was taken from if that was a Retina display too.

**Copy Text.** ⌘T reads the text in the selected screenshot and copies it, one line of the picture to a line. The reading is done by the text recognition that is part of macOS (Vision), on your Mac: nothing is sent anywhere and nothing is installed. It takes from a moment to a few seconds, and the footer says Reading text…, then Copied text or No text found, and the panel stays open. A recording is not read. How well it reads depends on the picture; small or stylised text can come out wrong or not at all.

**Move to Trash.** ⌘⌫ moves the selected screenshot or recording to the Trash, where it can be put back from. Cutter never deletes one. It leaves the grid at once, the next one is selected, and the panel stays open. There is no question first, as there is none in Finder.

- **How it looks.** On macOS 26 the panel is a sheet of the system's Liquid Glass; on macOS 13 to 15 it uses the standard blurred material. The selected screenshot is marked the way Finder marks a selected icon, in your accent colour.
- **Where it looks.** In the folder macOS saves screenshots to: the one chosen under Options in the Screenshot toolbar (⇧⌘5), or the Desktop when none was chosen. The panel does not name the folder while it lists screenshots; Show in Finder shows where one is. The folder is named in the message shown when it holds no screenshot, and in the one shown when Cutter may not read it.
- **What the panel shows.** The thumbnails with their dates, and below them the buttons and the number of items, which gives way for two seconds to a word about what was just done. It has no title.
- **What counts as a screenshot.** A picture that macOS marked as a screenshot when it saved it, whatever the file is called now, or one whose name starts with "Screenshot" (in English or in your Mac's language) or with your own screenshot name prefix.
- **What counts as a recording.** A `.mov` or `.mp4` that macOS marked as a screen capture, or one whose name starts with "Screen Recording". Recordings have a play badge and, in the corner of the thumbnail, how long they run (0:14, 1:05). Other movies in the folder are not shown, and neither are screenshots or recordings moved out of it.
- **How many.** The newest 30.
- **When it reads the folder.** Each time the panel opens, and again while it is open whenever something lands in the folder. Never while the panel is closed.
- **A screenshot you have just taken.** With the corner preview on, macOS saves a screenshot only when the preview has gone, about five seconds after you took it. Until then there is no file for Cutter to show. If the panel is open at that moment, the screenshot appears at the top by itself. To have screenshots saved at once, switch off Show Floating Thumbnail under Options in the Screenshot toolbar (⇧⌘5).
- **Permission.** If the folder is the Desktop, Documents or Downloads, macOS asks once, the first time the panel opens, whether Cutter may access files there. The panel closes while the question is up; open it again after answering. Cutter reads the screenshots to show them, changes a file only when you press Done in Markup, and moves one to the Trash only when you ask. Without the permission the panel says so; it can be given later under System Settings > Privacy & Security > Files and Folders. This feature does not need Accessibility access.
- **Not yet seen on a screen.** The full-size view, Copy Text, Move to Trash, the length on recordings, and the words and the button in the Markup window are covered by tests and by off-screen drawings with made-up pictures; the text recognition is run for real on pictures of made-up text. Not tried: the keys as the panel receives them, how the full-size view looks on the panel's glass, the real Trash, and ⇧ held on the editor's Done.

## Text and captures from a part of the screen

Two actions begin with macOS's own selection, the crosshair of ⇧⌘4: drag over a part of the screen, or press Esc to cancel. They are in the menu and have no shortcut until you give them one in Settings. Neither needs Accessibility access.

- **Copy Text from Screen Region** copies the text in what you selected. The selection is captured by macOS's screenshot tool (`screencapture -i -x`) into a file in a temporary folder of its own that only you can read. The text is read on your Mac, as for Copy Text above, and the folder is removed as soon as it has been read, as it is when you cancel or anything fails. Nothing is saved to your screenshots and nothing leaves the Mac. A beep says that no text was found or that reading failed; nothing on screen says that text was copied.
- **Capture and Mark Up** saves what you selected where macOS saves your screenshots, under a name like theirs (`Screenshot 2026-12-08 at 16.58.03.png`, with your own screenshot name if you set one), and opens it in Markup at once. Done leads to the screenshots panel with it selected, and ⇧ with Done copies it, as described above. Cancelling the selection saves nothing. Cancelling in Markup keeps the screenshot as it was captured.
- **One at a time.** While a selection is on screen, asking for another does nothing.
- **Permission.** The capturing is done by macOS's screenshot tool on Cutter's behalf, and macOS can ask for Screen Recording access for Cutter the first time. Without it the tool captures nothing useful.
- **The log** has outcomes, the number of lines and how long reading took. The text that was read is never in it, and neither is a file's name or path.
- **Not yet seen on a screen.** Neither action has been run for real: tests put a made-up picture where the screenshot tool would write one. Not tried: the crosshair coming up from a shortcut or the menu, what macOS asks about Screen Recording, and Markup opening on a fresh capture.

## Menu bar cleanup

Cutter can keep menu bar icons out of the way. It puts a divider, a thin upright line, in the menu bar just left of its own icon. Icons left of the divider are hidden. A click on Cutter's icon lists them, and choosing one in the list opens it.

| To | Do this |
| --- | --- |
| See the hidden icons | Click Cutter's icon |
| Open one | Click it in the list, or choose it with ↑ ↓ and press ↩ |
| Show them in the menu bar itself, or hide them there again | Show in menu bar in the list (Space), Toggle Hidden Menu Bar Icons in Cutter's menu, or a shortcut you gave that action |
| Hide an icon | Hold ⌘ and drag it to the left of the divider, while the icons show in the menu bar |
| Keep an icon in view | Hold ⌘ and drag it to the right of the divider |
| Open Cutter's menu | Right-click Cutter's icon, or Control-click it |

- **A click on Cutter's icon no longer opens its menu.** While the cleanup is on, the click opens the list and the menu is on the right button. Switch the cleanup off under Settings > Menu bar and every click opens the menu as before, and the divider is gone.
- **The list.** Each row is another app's icon in the menu bar: the app's icon, and the item's own title where it has one, otherwise the app's name. Spaces around a title are dropped. An item whose title is only a count, such as 3 or 99+, or a lone dot, is called by its app's name, and the count or the dot is shown at the end of its row. Cutter reads them through the Accessibility access it has for moving windows, each time the list opens, and keeps them only while it is open. Nothing about another app's icon is logged or saved. Without the access the list says so, and Show in menu bar still works. Esc or a click elsewhere closes the list.
- **How high the list is.** As high as what is in it: its rows and the button below them, or the few words it has when nothing is hidden, when it has no Accessibility access, or while it is still reading. It is 420 points at most, which holds about ten rows; with more, the rows scroll. On a display too low for that it ends 8 points short of the Dock or the display's lower edge. Its top edge stays 4 points under the menu bar at every height: when what is in it changes while it is open, it grows or shrinks at the bottom.
- **How the list comes and goes.** It drops in from under Cutter's icon: clear, a little smaller than itself and a few points higher at first, it settles on a short spring in about a third of a second and is fully visible well before that. Reading the icons takes a few hundredths of a second, and the list waits for that, open and clear, for up to 0.08 seconds, so that it comes in at the height it will have; only if the reading takes longer does it come in saying that it is looking, and change height when the answer is there. It leaves with a quicker fade and a small tuck back up, in a little over a tenth of a second. Until it has gone it is still open and has the keyboard, and a click on Cutter's icon in that time brings it back. Choosing an item, or Show in menu bar, closes it at once with no motion, so that nothing of the list is in the way of what happens in the menu bar next. With Reduce Motion on in System Settings > Accessibility > Display, the list only fades. This is what the code asks for and what its tests check; how it looks on the glass has not been checked on a screen.
- **Opening an item** shows the hidden icons in the menu bar and presses the item there once macOS has put it back, so its menu opens where it belongs; an item that is off the screen would open its menu off the screen. The icons hide again by the usual count. An item that takes no press has its app brought forward instead.
- **How it hides.** To hide, Cutter makes its divider very long, which pushes everything left of it off the screen; to show, it makes it short again. Nothing is done to the other apps' icons. The length is twice the width of your widest display, and never under 500 or over 10,000 points: every display shows the same icons, so a length fit for a laptop's display would leave them in view on a wider one beside it. It is worked out again when a display is plugged in or taken away.
- **When they hide.** When Cutter starts, and 10 seconds after they were shown in the menu bar. The count stands still while the list, Cutter's menu or its settings are open, while an item opened from the list has its menu up, and while the pointer is in the menu bar. Settings has Off, 5, 10, 15 and 30 seconds, and a switch for hiding at launch.
- **Where Cutter's items start out.** Cutter's icon at the right end of the other apps' icons and the divider just left of it. Every other app's icon is then left of the divider, and hidden: drag the ones you want in view to the right of the divider. At that end Cutter's icon is as far from a MacBook's camera housing as it can be. An item you have dragged keeps the place you gave it; Reset positions under Settings > Menu bar puts all of Cutter's items back.
- **A divider right of Cutter's icon hides nothing.** Dragged there, it would push Cutter's icon off the screen with the rest. Cutter checks the order before every hiding and leaves the divider short when it is wrong; Settings then says so. A moment after every hiding it also looks where its own icon is: if the icon is off every display, under a camera housing or within 24 points of one, the hiding is undone.
- **A MacBook's camera housing.** On a display with one, the icons have only the part of the menu bar right of it; `--diagnose` says how many points that is. When there is not room for all, macOS leaves the leftmost ones out, also while the hidden icons are shown. The list has those too, marked as behind the camera housing.
- **A second divider, off by default,** for icons that stay hidden when the others show. It is a dashed line left of the first. Its icons are in the list as well. ⌥-click Cutter's icon, or choose Show All Menu Bar Icons in its menu, to show them in the menu bar until the next hiding.
- **Showing without a click, off by default.** Two switches: show the hidden icons in the menu bar when the pointer rests for a moment there, and show them on scrolling down there, hide them on scrolling up. Both count on the right half of the menu bar only. While one is on, Cutter is told where the pointer moves or which way a scroll goes, in every app; it looks at nothing but whether the pointer is in the menu bar. With both off it is told nothing.
- **The dividers stay in the menu bar.** Cutter never hides them by taking them out, and makes them short before it quits, also when it is ended with `kill`.
- **macOS has a switch of its own.** Under System Settings > Menu Bar > Allow in the Menu Bar, macOS 26 can leave an app's icon out altogether, without telling the app. If Cutter's icon is missing, look there.
- **The log** has where Cutter's own icon and dividers are, in points, how long a hiding divider is, how many items the list had, how many frames it took to come in, and how high it was. Nothing else about any other app's icon is logged.

## Emoji search

⌃⌘E, or Emoji Search in the menu, opens a Liquid Glass bar centered in the upper-middle of the display under your pointer. Type immediately to filter emojis by name, shortcode, keyword, typo, or vibe (for example `"ship it"`, `"mind blown"`, `"fixing a bug"`, `"caffeine"`). Everything runs locally on your Mac with zero network calls.

| In the bar | Keyboard | Mouse |
| --- | --- | --- |
| Filter emojis live | Type | |
| Move selection | ← → ↑ ↓ | |
| Insert into the app in front | ↩ | Click an emoji |
| Copy without pasting | ⌥↩ or ⌘C | Right-click > Copy |
| Choose skin tone | | Click the tone button, or right-click |
| Clear search or close | Esc, ⌘W, or ⌃⌘E again | Click anywhere else |

- **How search works.** Cutter bundles a compact Unicode 16.0 CLDR emoji catalog (`scripts/generate-emoji-catalog.py`, Unicode-3.0 and MIT data) with shortcodes and everyday vibe tags, combined with Apple's built-in English `NLEmbedding` word vectors accelerated via `vDSP`. Strict relevance filtering narrows results cleanly as you type and collapses duplicate gendered variants unless gender is requested.
- **Insertion and clipboard hygiene.** Choosing an emoji writes it to the pasteboard marked transient (`org.nspasteboard.TransientType`) so clipboard managers ignore it, pastes into the frontmost app after the bar closes, and restores your previous clipboard automatically when Cutter has Clipboard Access. Without Accessibility access, pressing ↩ copies the emoji cleanly to the clipboard.
- **Recents and skin tones.** Recently used emojis and your preferred Fitzpatrick skin tone are saved in standard user defaults.

## Clipboard history

While Cutter runs it remembers what you copy. ⌃⌘V, or Show Clipboard History in the menu, opens a panel with those copies: the ones you pinned first, then the rest, newest first. Pick one and it is pasted into the app you were typing in. Type, and the list narrows to what holds what you typed.

| In the panel | Keyboard | Mouse |
| --- | --- | --- |
| Find an entry | Type | |
| Select what was typed, to type over it | ⌘A | |
| Choose an entry | ↑ ↓, Home, End | |
| Paste it into the app you are in | ↩ | Click the entry |
| Paste it as plain text | ⇧↩ | The Plain button, or right-click > Paste as Plain Text |
| Paste one of the first nine rows | ⌘1 to ⌘9 | |
| See it in full | Space, or ⌘Y | Right-click > Preview |
| Pin it, or let go of it | ⌘P | The Pin button, or right-click |
| Hide it like a credential, or show it normally | | Right-click > Hide as Credential, or Show Normally |
| Show a hidden entry in the preview | ⌘R | The Reveal button |
| Put it on the clipboard without pasting | ⌘C | Right-click > Copy |
| Take it out of the history | ⌫, or ⌘⌫ | The Remove button, or right-click > Remove |
| Forget everything that is not pinned | ⇧⌘⌫ | The Clear button |
| Close | Esc, or ⌃⌘V again | Click anywhere else |

- **What the panel shows.** The filter line, the list, and the buttons at the bottom with the number of entries. It has no title, and the keys in the table above are not written on it apart from those on the buttons. While entries are listed and macOS is not letting Cutter read the clipboard, a line under the filter says that Cutter is not recording.
- **Typing filters.** There is no field to click into: what you type while the panel is open shows in the line at the top of the panel and narrows the list at once. It is taken as words, and an entry is listed when every word is somewhere in it, in any order, whatever the case or the accents. Searched are the whole text of a text entry (not only the line its row shows), a link's address and its name, the names of copied files, and the name of the app the copy came from. A picture is found by its app only. The first match is selected, and the arrows, Home and End move through the matches.
- **While something is typed, the editing keys edit it.** ⌫ takes the last character off and never removes an entry; ⌥⌫ takes off a word; Space types a space. With nothing typed, ⌫ removes the selected entry and Space opens the preview. ⌘⌫ removes the selected entry either way, and ⌘Y previews either way. Space always closes a preview that is open, also over a filter, and leaves the filter as it was.
- **⌘A selects all of what was typed.** It shows on the system's selection colour, as selected text does in a text field. The next character typed takes its place, and ⌫ clears all of it, as does ⌥⌫; Esc clears the filter as ever. ↑, ↓, Home, End and every other key of the panel let go of the selection and do what they do. Only all of it can be selected, not a part. The selection is for typing over: no key puts what was typed on the clipboard, and ⌘C copies the selected entry as always. With nothing typed, ⌘A does nothing; the panel takes the key all the same and passes it on to nothing.
- **Esc goes back one step:** out of the preview, then out of the filter, then out of the panel. Emptying the filter keeps the entry that was selected, so what you found can be seen where it sits in the whole list.
- **Typing is what the keyboard sends.** Characters made with Shift or Option are typed. Characters that take two keys, such as an accent typed before its letter, and input methods are not supported: the panel reads the keys itself. Since accents do not matter to the search, the plain letter finds the accented one.
- **Plain text.** ⇧↩ pastes the entry's text and nothing else: no fonts, colours or links come along. Copied files go as their paths, one to a line. A picture has no text and is pasted as it is. The entry in the history keeps its formatting; only what goes on the clipboard for this paste is plain.
- **Numbers.** The first nine rows of the list as it stands, filtered or not, are pasted by ⌘1 to ⌘9, counted from the top. The rows do not show their numbers. The keys are the digit keys by their place on the keyboard, also on layouts where a digit needs Shift.
- **Preview.** Space shows the selected entry in full in place of the list, with no animation asked for: the whole of a text, in a typeface with characters of one width when it reads as code; a picture as large as the panel allows; every file of a copy of files with its path; a link's name and address; a colour as a large swatch. ↑ and ↓ show the next entry, Page Up and Page Down scroll a long text, ↩ pastes what is shown, and Space or Esc goes back to the list. Of a text longer than a megabyte the first megabyte is shown, with a line saying so. Whether text reads as code is a guess from how its lines begin and end. ⌘A in the preview of a text shows all of the text as selected; ⌘C then copies the entry, as ⌘C does without. The entry is what is shown, with its formatting, except in two cases: of a text over a megabyte only the first megabyte is shown, and a link copied by its name is shown with its address added below. The text in the preview cannot be selected in part, and in the preview of a picture, of files or of a colour ⌘A does nothing.
- **Pins.** ⌘P pins the selected entry: it moves above the entries that are not pinned, below the entries pinned before it, and shows a pin. Pinned entries keep their order, also when one is pasted or copied again, so the number a pin is pasted by stays the same. Clearing the history leaves them; removing one with ⌫ takes it out like any entry, and ⌘P again lets go of it, which puts it back among the others by its date. Pins are in memory like the rest and are gone when Cutter quits. Pinned entries count toward the history's limits, and an entry that would take the pinned ones past those limits is not pinned.
- **The panel opens on the first row below the pins,** which is the newest copy, so that ⌃⌘V and ↩ pastes what you copied last whether or not anything is pinned. The pins are above it, an arrow or a ⌘ digit away. One exception: when what you copied last is something that is pinned, the pin keeps its place and the panel still opens below the pins, on the copy before.

The panel looks and behaves like the screenshots panel. It has the keyboard while it is open and gives it back when it closes, and it closes whenever your attention goes elsewhere.

Each row says what the copy is and where it came from:

| The copy | Picture | Title | Below it |
| --- | --- | --- | --- |
| A web address | A link symbol | The site, then the part of the address that tells it from others: `example.com › guides/setup`. The link's own name instead, when the copy carried one | Link, the site if the title is a name, the app, the age |
| Text | A text symbol | Its first line that says something | Text, with its number of lines if it has more than one, the app, the age |
| A colour written out, such as `#FF9F0A` or `rgb(255, 159, 10)` | The colour | The colour as written, a hex colour in capitals | Color, the app, the age |
| A picture | The picture, small | Picture | Its size in pixels if that can be read, otherwise Picture, the app, the age |
| Files | The first file's icon | The file names | How many, and their folder if they are all in one, the app, the age |

Two links in the list with the same title and the same kind show more of their addresses, until they differ or there is no more of the address to show: first everything that follows the site, then the address as it was copied. So `example.com › a/b/c` becomes `example.com › a/b/c?id=1` when another link differs from it only after the `?`. Only the title and the kind are compared, not the app or the age, so two such links show more even when they were copied in different apps. Links with the same name keep the name and show more of the address in the line below, where it is cut to 80 characters, 40 from each end. A long address in a title is cut in the middle as well. So two long addresses that differ only in the middle can still look alike, and so does one address that was kept twice in different formats.

The small icon at the corner of the picture is the app Cutter takes the copy to be from: the app the copy names itself, or else the app that was in front when Cutter noticed the copy. Cutter notices a copy up to half a second after it is made, so a copy made just before you switch apps can be put down to the wrong one. Cutter keeps the app with the entry, in memory, and does not log it. The app's name and icon are found on your Mac from its bundle identifier; an app that cannot be found is left out.

Nothing is fetched to describe a copy. Titles come from the copy itself, icons from the apps and files on your Mac. No request is made for a copied link, so a row does not show the title of the page it leads to or the site's icon.

- **What is kept.** Text, with its formatting where the app you copied from offered rich text. Pictures. Files, as references to them, not their contents. Copying the same thing again moves its entry to the top.
- **A picture file copied with its picture keeps both.** Copying a screenshot in Cutter's screenshots panel puts it on the clipboard as a file and as a picture, so that it pastes as a picture where pictures go and as a file in Finder. The history keeps both, for a single copied file whose name says it is a picture, and the entry then offers the same two again. The row shows it as the file it is. Beside any other file, and beside several files, a picture on the clipboard is not read. The same rule applies to a picture file copied in Finder; whether Finder puts a picture beside it, and if so the file's contents or its icon, has not been looked at.
- **A picture copied with text that says nothing is a picture.** Some apps put empty text, spaces or a placeholder character on the clipboard beside a picture. Such a copy is kept as the picture. Text that says something still comes first, so a picture copied together with words is kept as those words.
- **What is not kept.** Anything a password manager or similar marks as concealed, transient or auto-generated (the [nspasteboard.org](http://nspasteboard.org) marks): Cutter looks at the mark and leaves the copy unread. Formats private to one app, so a copy from a spreadsheet, say, comes back as text. What was on the clipboard before Cutter started. A copy made on another of your devices (Universal Clipboard), which reading would fetch from that device. A single copy larger than 24 MB.
- **A secret without a mark is kept, and hidden if it is recognised.** A copied credential that carries no mark is in the history like any text, so that it can be pasted again, but the panel does not show it: see "Credentials" below. A secret that is not recognised shows like any text. Take it out with ⌫, hide it by hand, or clear the history.
- **Credentials.** Text that looks like a credential is hidden in the panel. Its row shows a lock and a row of dots, the same for every hidden entry, and below them its kind, how many characters it has, the app and the age. No character of it is shown, nor the site or name of an address, nor a colour.
  - **Recognised:** private keys in their BEGIN … PRIVATE KEY armour; keys and tokens of well-known services by how they begin and what follows; JWTs; an Authorization header with its value, or a bearer token on its own; an address with a name and password before the host; a line that gives a value to a name ending in password, secret, token, API key and the like. The kinds are Private key, API key, Access token, JWT, Auth header, Credentials URL, Password and Secret.
  - **Not recognised:** stand-ins such as `changeme`, `your-api-key`, `<token>`, `${VAR}`, a run of x, or true and false; code that names a secret without writing one out; ordinary addresses, paths, UUIDs, commit hashes and colours.
  - **It is a guess from the shape of the text and errs both ways.** A password that is an ordinary word on its own is not recognised; a well-formed made-up token in documentation is. Only text is looked at, and of a long text the first megabyte.
  - **Text copied in a password manager** that arrives without the mark of a secret is hidden as a password; with the mark it is not kept at all, as before. The managers are known by their bundle identifiers, a list written from memory and not checked against the apps.
  - **Searching** never matches what a hidden entry holds. It is found by the words credential, secret and hidden, by its kind, and by its app.
  - **Pasting is unchanged:** ↩, ⇧↩, ⌘1 to ⌘9, a click and ⌘C use the real value. Pinning, removing and clearing work as for any entry.
  - **The preview** of a hidden entry opens with a lock and a Reveal button in place of the entry. ⌘R or the button shows it, and again hides it; it is hidden again when another entry is selected and when the preview or the panel closes.
  - **By hand:** right-click > Hide as Credential hides any entry the same way, a picture, a colour or files too, as a Secret; Show Normally shows a hidden one. Copying the same thing again keeps what you chose.
- **Removed is gone at once.** When an entry leaves the history, removed, cleared, or given up for a newer copy, everything Cutter made of it goes in the same moment: its small picture, what its row said, what was searched of it, and the name and icon of its app if no other entry came from there. What was typed into the filter and what the preview showed are let go of when the panel closes.
- **How many.** The newest 100, and at most 128 MB in all; the oldest that are not pinned go first. The copy just made is always kept, so with everything else pinned the history can hold one entry more than that, or one copy's bytes more. For searching, the text of each text entry is kept a second time without case and accents, which is not counted in that.
- **Where it is kept.** In memory only. Nothing of the history is written to disk, and it is gone when Cutter quits.
- **Pasting.** Return puts the entry on the clipboard, closes the panel and pastes: Cutter presses the Paste item in the Edit menu of the app in front, which it finds by the mark macOS puts on that item, and sends ⌘V only in an app without one. The entry stays on the clipboard afterwards, as if you had just copied it. Pasting takes the Accessibility access Cutter already has; without it Return only puts the entry on the clipboard, for you to paste.
- **Permission to read the clipboard.** Recent versions of macOS can ask before an app reads the clipboard on its own, with a setting for each app under System Settings > Privacy & Security > Paste from Other Apps. Cutter reads what you copied only while that setting allows it without asking. Until then it looks at nothing but the clipboard's change count, keeps no history, and says so in the panel, where one press of Return makes macOS ask once, which is also what gets Cutter listed in that setting. Cutter may have to be quit and opened again after the setting is changed.
- **Where the work happens.** The clipboard is read on the main thread when its change count has moved. What follows happens on a queue of its own, one entry after the other, so the entries reach the history in the order they were copied: turning a TIFF into a smaller PNG, looking at the text for a credential, and working out how the entry is described and searched. An entry is in the history, and so on the screen, only after that, a moment after the copy; it is never shown before it is known whether to hide it. If the history is cleared meanwhile, it is not kept. Drawing a row reads nothing of its entry: titles, picture sizes, file icons and apps are worked out when the history changes.
- **The log** has counts, kinds and sizes. Nothing that was copied is ever in it, and nothing that was typed into the filter. Of a hidden entry it says that it is hidden, not what it was recognised as.
- **Not yet seen on a screen.** The filter, ⌘A, plain-text paste, the numbers, the preview, the pins and the hiding of credentials are covered by tests of what the panel does with each key and by off-screen drawings with made-up copies. The panel has been opened on a real screen, where ⌘A, which then had no meaning in it, was reported as not working. Not tried: that the keys reach the panel as the tests hand them over (⌘ with a letter or a digit while Cutter is not the active app, ⇧↩, characters typed with Option); how the filter line at the top, the selection colour and the preview look on the panel's glass and within its rounded corners; pasting plain text into another app; a copied picture file pasting as a picture again in a web or chat app; what Finder puts beside a copied picture file; and whether a large copy still makes the keyboard shortcuts hesitate.

## Shortcuts and other apps

A shortcut belongs to Cutter while Cutter runs: the frontmost app no longer receives it. The defaults are held with Control and Command, with Return, an arrow, S, E or V. One of them is a shortcut that many apps already have, and some apps use others of them:

- **⌃⌘S is the standard shortcut for View > Show Sidebar and Hide Sidebar.** SwiftUI's sidebar commands and the View menu of AppKit's standard app template both carry it, so many apps with a sidebar answer to it. While Cutter runs, ⌃⌘S opens Recent Screenshots instead, and the app in front does not get the key. To have the sidebar shortcut back, give Show Recent Screenshots other keys in Settings, or remove its shortcut. The recorder does not ask about ⌃⌘S: Cutter's list of shortcuts in common use does not have it.
- **macOS uses Control+Command with other keys as well:** ⌃⌘Q locks the screen, ⌃⌘F toggles full screen, and ⌃⌘Space opens the emoji picker on many Macs. No default is one of those.
- **Some apps have a use of their own for one of the defaults.** Finder opens the enclosing folder in a new window with ⌃⌘↑, and Xcode goes back and forward with ⌃⌘← and ⌃⌘→, for example. Such an app no longer receives the key while Cutter runs; give the action other keys in Settings if that is in your way.

These clashes follow from the keys that the apps and Cutter each use. None has been tried with Cutter running.

The defaults were Control and Option before. That is VoiceOver's modifier and what Rectangle and Magnet use by default, which Control and Command stays clear of. If you never chose a shortcut of your own, yours have moved with the defaults; a shortcut you chose in Settings is as you chose it, also if it is one of the earlier defaults.

macOS does not tell an app that another app has registered the same shortcut, so Cutter cannot warn about such a clash. If a shortcut does nothing or does the wrong thing, look for another app using it.

The recorder asks before it accepts a shortcut that already means something everywhere, such as ⌘Q, ⌘C, ⌘V, ⌘W or ⌘↩: press it a second time to use it anyway.

## Build

Requires macOS 13 or later and the Xcode Command Line Tools (`xcode-select --install`). Full Xcode is not needed.

```sh
./scripts/build-app.sh
open build/Cutter.app
```

Run the tests with `./scripts/test.sh`.

## First run

Cutter needs Accessibility access to move other apps' windows. On first launch it opens its settings window and explains this. Click **Open Accessibility Settings…**, turn on Cutter in the list, and the shortcuts start working without a relaunch. Until then Cutter registers none of its window shortcuts, so it does not swallow key presses it cannot act on. Showing the recent screenshots, opening the emoji picker and showing the clipboard history work without it; pasting from the history does not.

Cutter has no Dock icon. Open its settings from the menu of its menu bar icon (a right-click, while the menu bar cleanup is on), or by opening the app again while it runs.

## Signing

macOS ties the Accessibility permission to the app's code signature. So that the permission survives rebuilds, `build-app.sh` signs every build with the same self-signed certificate. It creates the certificate on the first build, in a keychain of its own under `~/Library/Application Support/Cutter/signing`. Your login keychain and keychain search list are not touched.

**This weakens the Accessibility permission, and you should know how.** The signing keychain's password is written in `scripts/signing.env` and the keychain never locks. Any process running as you can therefore sign a program of its choice as Cutter. macOS then treats that program as Cutter, so it has Cutter's Accessibility access without asking you: it can read and control every app's windows and send them input. Without the certificate, such a process would have to get you to grant it access itself. The certificate gives nothing to an attacker who cannot already run code as you.

- To avoid the trade-off, build with `CUTTER_SIGNING=adhoc ./scripts/build-app.sh` and delete the signing folder. Access must then be granted again after every build.
- To remove the certificate, delete that folder. The next build creates a new one, and macOS will ask for Accessibility access again.
- If Cutter is switched on under Accessibility but still says it needs access, the entry belongs to an older signature. Remove it with `tccutil reset Accessibility com.ericzakariasson.Cutter` and grant access again.

## Troubleshooting

```sh
build/Cutter.app/Contents/MacOS/Cutter --diagnose
```

prints the screens Cutter sees, how high the menu bar is on each and how much room the icons have beside a camera housing, the menu bar cleanup settings, and the configured shortcuts. It only reads, so it is safe while Cutter is running. Run from a terminal, its "Accessibility access" line reports the terminal's permission, not Cutter's.

```sh
open -n build/Cutter.app --stdout /tmp/cutter-self-test.log --args --self-test
cat /tmp/cutter-self-test.log
```

checks placement end to end once Cutter has Accessibility access. On each screen it opens a small window of its own, applies every placement to it and reports where the window ended up. It then makes that window's app stop responding and checks that Cutter gives up on it within about a second, and with several screens it sends a window once around all of them. It moves no other window. A screen showing a full-screen app is skipped for the placements, because a new window cannot open there.

To try a build while the copy in `build/` is running, put it elsewhere with `CUTTER_APP_DIR=<dir> ./scripts/build-app.sh`. Add `CUTTER_BUNDLE_ID=<another id>` for a copy with settings of its own that can run next to the real one; it has no Accessibility access until you grant it.

## Adding a placement

Add a case to `WindowAction` in `Sources/CutterCore/WindowAction.swift` with a title and the fraction of the screen it covers, and give it an icon in `Sources/Cutter/SettingsView.swift`. The compiler points at both places. The settings window, the menu and shortcut storage pick the new action up on their own.

## Layout

- `Sources/CutterCore`: actions, frame math, the shortcut model and its storage, the rules for finding screenshots, and the clipboard history with its rules for what is kept. No AppKit; covered by unit tests.
- `Sources/Cutter`: the app. Global shortcuts (`HotKeyCenter`), window control through the Accessibility API (`WindowManager`), the permission flow, the menu, the settings window, the screenshots panel (`ScreenshotPanelController`), the semantic emoji bar (`EmojiBarController`, `EmojiSemanticIndex`, `EmojiInserter`) and the clipboard history (`ClipboardRecorder`, `ClipboardPanelController`, `ClipboardPaster`).
- `Sources/CutterDemo`: draws the animation above, `docs/demo.gif`, off-screen. Run `./scripts/make-demo.sh` to regenerate it after changing the placements or the default shortcuts; add `--mp4 <file>` for an H.264 movie as well.
- `scripts`: building, signing and testing. `make-icon.swift` draws `Support/AppIcon.icns`.

The icon in the menu bar is not a file. `MenuBarIcon` in `Sources/Cutter` draws it: a window with rounded corners and its left half filled, as a template image that macOS colours for a light or a dark menu bar. The dividers of the menu bar cleanup are drawn the same way, in `MenuBarCleanupController`; the list of hidden icons is `MenuBarDropdown` with `MenuBarExtras`, and the sums are in `MenuBarCleanupConfiguration` in `Sources/CutterCore`.

## Known limits

- A window in native full screen ignores placements and display moves; leave full screen first.
- A display that is showing a full-screen app has no desktop for another window to land on, so a window sent there may not appear.
- An app that has stopped responding cannot be moved. Cutter waits about a second for it and then beeps.
- Some windows refuse a size (minimum sizes, fixed-size dialogs, terminals that resize in whole characters). Cutter then keeps the window against the screen edges the placement touches.
- The build is for this Mac's architecture only.
