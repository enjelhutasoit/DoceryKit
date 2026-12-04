# Verify and publish 1.0.0

Both PR and main run independent package/server/build and simulator jobs. The simulator driver uses one installed device with two build jobs. If hosted runners lack a compatible runtime, record the inventory and successful equivalent local simulator evidence on the exact release candidate before authorizing any manual release. Stop after three failed CI runs.

The final release merge commit title starts with **Release DoceryKit 1.0.0**. Only a verified main push with this title, or a manual run on main, can enter the publication job. The job retrieves media from the successful simulator job in the same run and verifies a clean remote consumer at the merged SHA. It then creates the annotated tag, verifies the exact tag from a second fresh consumer, and publishes GitHub Release 1.0.0 with the matching screenshot, recording and toolchain inventory.

If verification fails after the tag is pushed, preserve the tag and leave publication pending for owner review.
