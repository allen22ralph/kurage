# Patched copy of media_kit_video 2.0.1

Only change: `windows/angle_surface_manager.{h,cc}`, `Read()`. Upstream
copies the finished video frame into the texture Flutter reads and only
flushes the copy, so Flutter could sample a half-copied frame (a tear line
in the video, independent of vsync or display settings). The patch waits
on a D3D11 event query until the copy has finished. Used through
`dependency_overrides` in pubspec.yaml. `example/` was left out.

To update: copy the new upstream package here and re-apply that change
(search for "Kurage patch").
