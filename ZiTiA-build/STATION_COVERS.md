# Station covers

ZiTiA can display a bundled image for a station, album, or DJ playlist. If no image is configured or the asset cannot be found, the existing generated cover is shown in the grid and on the detail page.

1. Add an image set to `ZiTiA/Assets.xcassets` in Xcode, for example `flash-fm-cover`. Add the image to the set and make sure it is included in the ZiTiA app target.
2. In `ZiTiA/gta-vi.json`, find the matching entry in `stations` and add `"coverAssetName": "flash-fm-cover"`. The value must match the Xcode image set name exactly.
3. Build and run. The image is cropped to the square cover shape. The station background continues to use ZiTiA's generated palette.

For example:

```json
{
  "id": "flash-fm",
  "name": "Flash FM",
  "coverAssetName": "flash-fm-cover"
}
```

Seven stations use backgrounds and logos from https://www.rockstargames.com/VI/music, stored as separate image sets. The catalogue stores their asset names and source page. Fourteen stations use 640-pixel square Spotify playlist covers. The Wipe uses its original 217 × 216 radio-wheel artwork. Each station entry records its source URL.

These official assets were added for local development; distribution rights have not been verified. Confirm authorization before distributing the app with these assets. ZiTiA does not automatically download station artwork.
