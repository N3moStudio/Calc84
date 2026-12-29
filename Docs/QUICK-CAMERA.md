# Quick Camera

Finish setting up Calc84 first. On either keypad, tap **Camera** at the top right. Allow camera access when iOS asks. Opening Camera starts a preview. A photo or video always requires a separate tap.

- In **Photo**, press the white shutter. You can take another photo after the save completes.
- In **Video**, allow microphone access for sound. A crossed-out microphone means the video will be silent. Tap the red shutter to start. While recording, the timer, Recording label and square stop control stay visible.
- **Stop** saves the video and keeps Camera open. **Done** finishes any recording and returns to the calculator. The circular arrows switch cameras before you take a shot.

Camera has no gallery or link to Library. To see your captures, enter your usual calculator code and hold Equals. If Double Equals is blocking entry, lift that extra block first. A new capture starts with **Hide Preview** and **Cloud Lock** on. Use Details to change either. Photo Lock is separate.

## Keep your captures

Wait for **Saved**, then open Library with your code. Confirm the new snaps arrived before deleting, replacing or updating the app. A capture waiting on this phone is outside your Library backup. Once it joins Library, an encrypted Files backup includes it. Calc84 never adds a camera capture to Apple Photos automatically.

Leaving the app or locking the phone ends the camera session. A recording cut short may have only a playable portion. Force quitting before the file finishes can lose an unfinished capture. If Calc84 cannot verify a save, keep the app installed, free up space if needed and unlock Library again. A readable pending capture can finish on the next unlock.

## Implementation and device checks

The camera uses AVFoundation in the foreground. Its files stay in a separate, backup-excluded Application Support directory with complete file protection. The app seals completed media with its existing streaming file format and a separate device-only Keychain key. A stable capture ID lets a retry acknowledge a verified copy that already arrived. Recovery and setup alone do not drain the queue.

Use a disposable installation and synthetic subjects for hardware review. Check both permission choices, front and rear orientation, silent video, the timer and Stop, a call during recording, screen lock, low storage and relaunch. Confirm Photos is unchanged, captures are visible only after code entry, protected previews never flash in the grid and each completed shot appears once. A simulator can check the toolbar and unavailable-camera behavior. It cannot establish that recording, device file protection or interruption handling works on a physical iPhone.
