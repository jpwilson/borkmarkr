# Bookmark Bay

Visit `/palace/` for the sample library, `/palace/?mine` for a signed-in player's map, and `/palace/?flight` for the 3D tour. The home page and map share the same origin and sign-in session. For a local preview, run `python3 -m http.server 8794 --bind 127.0.0.1 -d docs` from the project root.

## Explore the island

The default map renders a Three.js world. Drag to rotate and tilt, zoom with the wheel or a pinch, and press Orbit to circle the island. The eye hides labels. The crosshair, Map and Escape reset the camera. Fly tour uses the same world with playback and seeking controls. The illustrated overview supports pan, zoom and clickable locations on devices without WebGL.

Select a category, a camp or a landmark. The telescope, lighthouse, ship, temple, aqueduct, bridges, village and glowing sea cave can all be clicked with the labels off. The balloon chooses a random bookmark. The cave opens the whole archive. Each populated zone has a hidden compass piece. Finds persist in the same browser for the current player.

A flight takes you into the selected location. Inside, a high-resolution panoramic backdrop provides the scenery. A second perspective camera renders glowing markers and particles in front of it. Use + and − to zoom, drag while zoomed to pan, and press 0 to reset. The number of displayed markers adapts to the viewport. Select a marker to inspect its link, put it on a shelf or open it. Arrow keys step through saves. Page Up and Page Down jump between groups. The slash key focuses search. Escape, Island and browser Back return to the map. The original viewing angle is preserved.

## Scoring

- Saved counts active links in the selected topic. Each contributes 1 XP.
- Revisited counts distinct links with a positive open signal in bookmarker or a visit in the Bay. Each contributes 10 XP. Previewing a zone does not count.
- Organized counts distinct links assigned to Bay shelves. Each contributes 15 XP. Moving a link between shelves preserves its score. Removing it from a shelf removes those points.
- The Up next filter includes My order. Arrows move items within the queue. The order, daily quest bonuses, streak and demo progress live in this browser. They use a separate storage key per account. Clearing site data removes that local progress.
- One zone star requires opening and shelving five links in a zone, or all available links if there are fewer than five. Island Match draws up to five questions from the current library. A score of 80% or better wins.
- The sample Fitness board has 99 simulated rivals. Each real leaderboard starts empty. Ranks are per topic and skill, with ties sharing a rank. The board shows the top 100 plus your own result. It counts self-reported activity and is intended for friendly competition.

## Release

Apply [migration 0020](../supabase/migrations/0020_bookmark_bay.sql) after the existing migrations in the target Supabase project, then publish the static `docs/` site. The game never edits original bookmark rows. The new tables hold private visits and shelf choices, plus membership in explicitly joined topics. Other participants see only a randomly assigned alias and the three counts for that topic. Leaving removes the membership. Custom categories remain private.

The browser can still play locally if the new tables are unavailable. Pending shelf and visit changes retry when loading the account after sync is restored. The map loads the most recent 10,000 links. Live ranks use all active bookmarks. Existing capture tests can use `?capture` and the `window.palace` hooks.

Run `node Scripts/test_palace.mjs`, `node Scripts/test_bay.mjs`, `node Scripts/test_bay_sql.mjs` and `node Scripts/check-seo.mjs`. The SQL test uses PGlite and never accesses a live project.

For a browser regression check, start the preview server on port 8794, then run `python3 Scripts/test_bay_browser.py` with Python Playwright and Chromium installed. An optional directory argument saves screenshots. This checks the sample library only. It exercises both WebGL and the fallback, including terrain selection, category controls, shelves, the hidden object, rankings, phone layout and camera movement.

## Artwork

The live world uses real meshes for the landforms, buildings, bridges, boat, balloon and jungle. The renderer uses the cloud bank, canopy and ocean from the landscape artwork as additional material textures. Static sun shadows are rendered once per world. The [vendor folder](../docs/palace/vendor) includes the local Three.js module, Inter, Cormorant Garamond and their licenses.

The built-in imagegen tool created the files under [docs/palace/art](../docs/palace/art). The first landscape used the supplied Library Island screenshot. The second pass added landmarks. The portrait and square versions extend the updated artwork for the fallback map. The environment backgrounds are individual generated views, so their perspective and details can differ from the live mesh.

### Original landscape reference

The first image served as the input to the landscape edit.

```text
Use case: photorealistic-natural, exact composition match. Source image is a screenshot of the island in my project. Remaster it as a spectacular ULTRA PHOTOREALISTIC, full bleed 16:9 landscape aerial drone photograph, like a real untouched mountainous tropical island shot in the South Pacific on an IMAX cinema camera by a top geography documentary crew. The island itself is the hero. Preserve this SINGLE island's shape, layout, viewpoint, location and scale of all major features. Remove ALL of the UI, text, labels, graphics, mini map, bars, icons, lights from the game, markers and panels so this is pure pristine photography. Must not look like a game render, CGI or an illustration.
COMPOSITION: oblique aerial view at the same pitch as the provided image. Wide aspect, top 14% a glowing atmospheric pale peach sunrise sky and hazy distant horizon, then open sea extending behind the island. The full island visible surrounded by the sea. Single continuous lush green mountainous tropical island, its coast from x 15% to 78%, from y 25% down to y 89% leaving a band of water below the bottom corner. Rear mid-left around x 45%, the highest mountain volcanic ridge, a jagged caldera rim with wisp of drifting volcanic steam from the summit. Rugged forested highlands on the left. Threadlike tall thin white waterfalls dropping down from a high cliff on the left into a lush deep river valley. On the sunny mid front-right slope, x 55% y 60%, a small but clearly recognizable ancient stepped stone pyramid temple complex weathered warm sandstone, real jungle archaeology, perhaps just 5% of frame width, sunlit stone stairs, gently overgrown. On right side an exquisite white sand crescent turquoise lagoon with intricate coral reef patterns and foaming surf. Several tall weathered limestone sea stacks and karst towers of differing sizes with overgrown vegetation rising out of the open ocean to right of island as in reference. Realistic natural formations with irregular spacing, steep rock faces, tiny white surf crashing around their bases. At front of island dark stratified weathered cliffs and a small beach fringed with coconut palms.
LIGHT: golden hour, raking soft warm sunlight from left catching the ridges, shafts of light and delicate mist in the valleys, rich emerald foliage, cool moody shadows with readable detail, sea water rich deep petrol blue graduating to stunning clear turquoise in the shallows. Subtle filmic contrast. Finely detailed natural tropical rainforest with thousands of individually distinct tiny trees. Absolutely real world geography, sharp aerial photography, realistic fine wind ripples, rock micro-details, atmospheric perspective, extremely detailed high resolution. NOT a toy, not stylized, no low-poly, no fantasy, no tilt shift, no plastic, no overly saturated HDR. No text or UI whatsoever.
```

### Landscape and lighting reference

[bay.webp](../docs/palace/art/bay.webp)

```text
Use case: precise photorealistic environment edit of the supplied island photograph. KEEP THIS EXACT SINGLE ISLAND, geography, scale, horizon, viewpoint, photorealistic aerial camera and lighting, but turn it into a staggeringly beautiful MYSTERIOUS LOST EXPEDITION ISLAND, full of small, intriguing, realistic human details you want to explore. A wide 16:9 high resolution full-bleed cinematic movie photograph of a real, remote, lived-in island, richly detailed like discovery documentary still photography. Golden hour sun from the left, wisps of mist in the jungle canopy, dramatic deep emerald cool shadows. Keep the lush forest dominant. Every addition is tiny but beautifully detailed and believably situated.
1. At the high peak on the LEFT add an old astronomical observatory building with a distinctive patinated copper green dome, a long brass telescope and small terraces. A spectacular long sagging rope suspension bridge with a few red pennants stretching across IN FRONT of the taller, lush white WATERFALL at lower left, in the mist. Ruined mossy stone aqueduct arches over the river that descends through the middle left of the island.
2. The volcano in the rear center has a visible plume of smoke, with slender glowing orange fissures of molten lava snaking down into the caldera, contrast against dark volcanic rock. A single SMALL vintage burnt-orange and ivory striped explorer hot air balloon floating over the ocean off the right of the volcano.
3. Keep the great ancient Mayan pyramid temple in the middle right jungle, really bring out the warm sandstone, open a small clearing at its feet leading to an avenue of mossy statues from a gold-lit entrance. A few glowing lanterns in the jungle.
4. A little fishing and exploration camp of wooden huts on stilts with rusty red roofs and warm lights over the sheltered FRONT LEFT beach, wooden boardwalks, little boats. In the very front cliffs, a mysterious arched natural sea cave with bioluminescent cyan glow inside and dramatic white surf.
5. A white and weathered red striped tall lighthouse with warm lit lantern stands on a rocky headland on the middle right where jungle meets sea near the beautiful turquoise lagoon. A historic shipwreck with broken masts and tattered deep red sails resting on the shallow coral reef off the right front of island. Sea stacks, with a very narrow footbridge between two of them. Bright turquoise reef shallows and darker ocean.
Keep every new structure at a small realistic scale, dwarfed by the huge island itself. It must feel utterly real and breathtaking. Not a toy, not a video game render, no illustration, no sci fi, no cartoon. NO text, labels, graphics, borders, UI, frames or writing.
```

### Square overview

[bay-square.webp](../docs/palace/art/bay-square.webp)

```text
Use case: photorealistic-natural. Change ONLY the aspect ratio by extending the photograph to a SQUARE 1:1 picture, with the island centered vertically, volcano about 24 percent from top, glowing cave about 75 percent down the image. Keep the EXACT same location, angle, all features and geography of this image. The whole island should fit edge to edge across the width so that ALL the important landmarks are clearly visible. Keep the observatory at upper left, volcano with orange glowing lava and smoke at rear center, small orange hot air balloon over ocean to its right, bridge in front of tall waterfalls on the left, aqueduct, stilt village on left, the temple near center right, lighthouse, limestone towers, glowing blue cave at front of island and the ruined red-sailed wooden shipwreck in the bottom right reef. Do NOT crop out any landmarks. Extend the deep blue ocean above and below the island and golden-hour sky above. Photorealistic, cinematic beautiful rainforest. Very high resolution. Keep every tiny intricate detail crystal clear. No writing, words, text, labels, user interface or borders. No illustration.
```

### Portrait overview

[bay-tall.webp](../docs/palace/art/bay-tall.webp)

```text
Use case: photorealistic-natural. Change ONLY the aspect ratio by extending the photograph to a TALL, vertical PORTRAIT 9:16 mobile phone wallpaper, with the island in the middle of the picture, with open sea below and sky above. Volcano approximately 32 percent from the top, glowing cave about 67 percent down the picture. Keep the EXACT same location, angle, all features and geography of this image. The whole island should fit edge to edge across the width so that ALL the important landmarks are clearly visible. Keep the observatory at upper left, volcano with orange glowing lava and smoke at rear center, small orange hot air balloon over ocean to its right, bridge in front of tall waterfalls on the left, aqueduct, stilt village on left, the temple near center right, lighthouse, limestone towers, glowing blue cave at front of island and the ruined red-sailed wooden shipwreck in the bottom right reef. Do NOT crop out any landmarks. Extend the deep blue ocean above and below the island and golden-hour sky above. Photorealistic, cinematic beautiful rainforest. Very high resolution. Keep every tiny intricate detail crystal clear. No writing, words, text, labels, user interface or borders. No illustration.
```

### Location backgrounds

Each location used the landscape artwork and the common prompt below, followed by its scene description.

```text
Use case: photorealistic-natural. Create ONE full bleed, maximum resolution 16:9 wide landscape cinematic PHOTOGRAPH as an immersive environment for my exploration game. The supplied island is a location and continuity reference only. The drone has flown far into that island and now the camera is WITHIN its rain forest, just above ground. Do not show the whole island. A breathtaking real world place, National Geographic adventure feature on an IMAX 65mm camera, 24mm rectilinear lens, finely resolved natural detail. Create a compelling foreground, middle ground and spectacular central background. Keep deep focus. Golden hour sunlight shafts from the upper left, a delicate atmospheric mist, realistic shadows, richly graded deep forest greens and blue-green shadows, finely detailed texture of warm weathered stone, moss, water, fern fronds, individual leaves lit at the edges. The still dark trees and natural details along the left and right frame edges draw the eye into the luminous central depth. Keep the principal subject inside central third and avoid tangles obscuring it. No people. Absolutely NO TEXT, no signs, symbols, UI, glowing lights, panels, mockups, overlays, borders, no split images, no illustration, no videogame render, no fantasy, no CGI, no smeared surfaces or excessive bloom. This must look like a 100% real photograph taken in a remote tropical wilderness. Render exquisite, sharp, high resolution detail.
```

### Temple

[places/temple.webp](../docs/palace/art/places/temple.webp)

```text
Scene: Temple Terraces. You have flown into the archaeological site on the island. Standing on a weathered stone terrace facing directly down a stone causeway toward the spectacular ancient stepped Mayan pyramid temple from the source photograph. On the center axis is the complete sunlit ochre stone pyramid rising up just above the rainforest, framed by massive, soaring tropical trees with vines and ferns. Its little stone shrine on the summit is at 22% down the frame, its bottom steps at 58% down, long stairway up the middle, warm late sun on carving details. In midground there are low overgrown ruins with intriguing intricately carved stelae, sacred courtyards and terraces off to the left and right among giant mossy tree roots, lush foliage. Several beautiful natural flat stone surfaces of different heights to the left and right. Broken pavers in foreground with small reflective rain pools. Gorgeous cinematic scale, the thrill of being in the clearing.
```

### Volcano

[places/volcano.webp](../docs/palace/art/places/volcano.webp)

```text
Scene: Caldera Ridge. On the jungle rim of the smoldering tropical volcano, looking past tall tree ferns, clumps of wild orchids, backlit palm fronds and weathered basalt boulders towards the awe-inspiring dramatic jagged caldera walls. In the middle distance in the central third an open volcanic bowl, broke ridges catching golden side light, thin tendrils of luminous white volcanic STEAM rise through mist into soft pale peach sky. Black volcanic rocks amidst lush tropical vegetation and gigantic ferns in the front, dark massive trees frame left and right. A rough trail goes through several rocky overlooks like steps into the depth of the scene. Fine detail and sun rays. The caldera at center has a stunning bright orange active lava vent, a glowing orange fissure flows down the dark rocky slope at center flanked by smoke, and rusty abandoned mining gear and a wooden trestle bridge are visible below the near overlook. No explosions.
```

### Karst

[places/karst.webp](../docs/palace/art/places/karst.webp)

```text
Scene: Karst Shore. Standing at the water's edge on a low rocky beach in a hidden turquoise bay underneath a tropical rainforest. Looking through towering trees and broad palm leaves from the forest onto the beautiful limestone sea towers of this island soaring out of the lagoon. Two or three very tall jagged dark ribbed limestone spires in the middle distance, golden sided, moss and tiny trees growing up them, framed by lush dark headlands, more spires behind them fading into golden ocean mist. Pale turquoise water with gentle reflections. A chain of large flat weathered rocks and small shell beaches curve from the foreground to the left and right, ferns and green vines hanging over them, tiny waves lapping at rocks. Sunrays coming in from left. A gravity-defying, thin, long, high rope bridge suspended between two limestone sea stacks with a few torn dark red pennants. A cave in the side of a distant stack, turquoise glow at water level, and a little wooden sailboat with a sun-faded triangular terracotta sail in front of it.
```

### River

[places/river.webp](../docs/palace/art/places/river.webp)

```text
Scene: River Valley. Floating just above the water in a lush mystical but real tropical river valley within the island. Looking along a beautiful sinuous, meandering, clear deep teal river with glittering golden light reflections, flowing from misty steep rainforest mountains deep in the distance at center towards bottom center. Huge ancient trees with twisting roots, tall palms, wild banana leaves and ferns overhang the quiet water from banks on both sides, vine tendrils hanging from the canopy. Beautiful dappled sunlight lighting the lush shores. A series of inviting moss covered flat rocky outcrops and little shingle bars jut into the water along left and right. Foreground large dark moss rocks and river pebbles. A captivating ruin in the center distance: a very old intricately carved jungle stone arched aqueduct overgrown with vines spans the river, several ruined tall arches. A tiny wooden canoe with a deep red canvas cover is moored in the right foreground.
```

### Falls

[places/falls.webp](../docs/palace/art/places/falls.webp)

```text
Scene: Cliffside Falls. Looking over a pristine clear deep teal plunge pool, directly at a soaring and exquisitely detailed triple tropical waterfall cascading down enormous dark, lusciously overgrown volcanic cliffs, down several terraces of wet basalt, brightest majestic tall waterfall centered, fine white water streaming into the pool. Beautiful slanting golden sun streaks cutting the fine spray. Lush treetops above and a hint of sky. Rocky fern-covered banks and huge mossy stone outcrops extending into the water on either side at different depths. Foreground rainforest leaves in partial shade. Deep pools of swirling water, moss and exposed rock, orchids. A breathtaking secret sanctuary deep in the rainforest. A thrilling long, delicate, sagging rope suspension bridge with weathered planks and a few tiny rust red pennants crosses high in front of the cascade between jungle-covered cliffs. A mysterious dark cave beneath the falls is just visible through the spray.
```

### Swamp

[places/swamp.webp](../docs/palace/art/places/swamp.webp)

```text
Scene: Mangrove Marsh. From beneath ancient tropical mangroves look along a clear mirror-like jungle channel into the misty distance. A breathtaking sunlit green secret waterway opens out at the center. Aged trees have elegant complex stilted roots reaching out of water on both sides like natural arches, arching branches and hanging lianas, thousands of tiny leaves catching light. Lovely warm sunbeams streaming through air. Ferns growing on roots and orchids, tiny floating lily pads among reflections in foreground. Flat dry outcrops along edges at different distances. The view is of a beautiful thriving, mysterious wetland ecosystem. A tiny hidden field station, timber huts on stilts with small warm lamps and red tin roofs are strung together along the right bank by a precarious rustic wooden boardwalk, with a single canoe moored below them. Sunlit insects in the air.
```

### Lagoon

[places/lagoon.webp](../docs/palace/art/places/lagoon.webp)

```text
Scene: Turquoise Lagoon. Standing among the coconut palms on the shore of this island's most exquisite hidden beach, looking down the white-gold crescent sandy beach into the distance, the sparkling crystal clear pale aqua lagoon at the center, natural reef patterns visible below the surface of the water, tiny gentle waves, distant curving lush rainforest over the far side of the cove, and a glimpse out to the deep ocean beyond. A leaning coconut palm with sunlit fronds frames the view from the left. Dark volcanic rocks edge the beach on both sides, varied levels of foliage and exposed tree roots in foreground. Pale luminous golden hour sunlight from left. Fine real photo textures in rocks, foliage, and ripples. Among the shallow rocks to the right, a beautiful, mysterious wreck of an old wooden sailing ship listing to one side, broken masts and tattered deep red sails still attached. On the distant rocky promontory on the left, a little vintage striped red and ivory lighthouse with warm sweeping light.
```

### Highland

[places/highland.webp](../docs/palace/art/places/highland.webp)

```text
Scene: Canopy Highlands. High in a cloud forest on one of the tall ridges of the island. Standing on the walkway of a striking rustic wooden suspension bridge with weathered wooden slats, braided rope cables, running from bottom center into the distant luminous misty forest canopy. Dramatic vista of treetops receding down into a sunlit valley far below the bridge. Massive epiphyte-covered tropical trees with sunlit vines and gigantic ferns framing each side at different depths, a toucan perched on a branch off to the right. Golden sunbeams streaming through the trees. Gorgeous ancient mossy tree trunks, warm grain of wood, deep focus on a stunning canopy adventure. The bridge leads to a magnificent abandoned 19th century stone astronomical observatory with a huge copper green domed roof, a large brass telescope pointing to the sky, sitting high among giant trees on the far side in the center, softened by sunrays. No people.
```

### Crater

[places/crater.webp](../docs/palace/art/places/crater.webp)

```text
Scene: Mirror Crater. A stunningly beautiful, remote mirror-still jade green crater lake in the very heart of the island, enclosed in sheer forest-covered ridges in the distance with pale luminous mists hanging among them. A tiny richly green island in the center of the lake. Extraordinary perfect reflections of mountain peaks and trees in the lake water at center. View from among lush bamboo forest, boulders and emerald moss, tree fern fronds in foreground. Giant weathered boulders extend into the water on the forested shore to left and right at different depths. A great tree above us on right, side lit. On the central island a ring of ancient stone monoliths stands above the lake around a striking sculpted round stone portal, weathered and half overgrown. Golden shafts of sunlight reaching through it. No houses or boats.
```

### Cave

[places/cave.webp](../docs/palace/art/places/cave.webp)

```text
Scene: The hidden library of the island. A spectacular VAST tropical natural sea cave, standing on a dry ledge just inside the dark sea cavern looking out through a dramatic high archway of rock at vibrant blue-green sunset lagoon, distant karst islands, and forest outside. Shimmering luminous blue bioluminescent waters lap at the base of the cave, sparkling, casting cyan caustics on rocks. Gorgeous rock formations, hanging vines. A forgotten explorer's archive lives inside the cavern with an antique writing desk and tall weathered wooden bookshelves packed with old leather-bound books set on the raised stone terraces to the left and right of the view, warm glowing brass oil lanterns, a large old brass telescope, wooden ladders, rope, treasure chests, and narrow timber footbridges across the water. Warm lantern light, spectacular atmosphere. Real natural light reflected in rippling water. No text. No modern objects.
```

### Forest floor, rock, palm and reef

[ground.webp](../docs/palace/art/ground.webp)

```text
Use case: photorealistic-natural. A perfectly square seamless tileable PBR texture atlas of EXACTLY FOUR equal size square quadrants, edge to edge without any space, no borders and no text. The dividing lines are EXACTLY at the vertical and horizontal centers. Each quadrant is a real-world orthographic aerial texture, natural looking, photorealistic high resolution, evenly lit with gentle natural contact occlusion. TOP LEFT: directly overhead straight down aerial drone photograph of an unbroken lush emerald tropical rainforest tree canopy covering every pixel, hundreds of distinct natural irregular tree crowns of different sizes, from deep green to soft warm green, fine leaf detail, no gaps or roads. TOP RIGHT: close-up of a dark volcanic gray-brown rough basalt and limestone vertical cliff face from a tropical island, sharply detailed stone layers, erosion cracks, mineral lines, slight moss only in cracks, riven weathered rough stone. BOTTOM LEFT: aerial straight down close-up of dense lush palm trees and tropical foliage crowns in a jungle, intricate individual fronds in warm yellow-green and olive tones filling the square, about 60 trees, very high detail. BOTTOM RIGHT: straight down aerial shot of a shallow tropical coral reef, natural irregular complex patch reef patterns, patchy darker coral formations on a pale white sandy seabed under crystal clear shallow aquamarine turquoise seawater, absolutely NO land. ALL four images fill the canvas edge to edge. Real photography. No 3d graphics, no writing, no labels, no outlines or borders, no white space, no gutters or bevel.
```

### Leaf cluster cutouts

[leaves.webp](../docs/palace/art/leaves.webp)

```text
Use case: photorealistic-natural. Create a texture for a 3D nature environment, a single ultra-realistic photographic cutout on transparent background of one dense cluster of sunlit rainforest foliage, isolated. A roughly circular broad domed clump of hundreds of tiny green leaves of a tropical tree, seen at an oblique angle from above. It should look as if someone has cut out the uppermost half of a mature tropical tree crown, a natural broadleaf branch with many overlapping sprays of leaves in a wild, natural slightly irregular formation. Tiny gaps between the leaves especially on edges with a detailed, delicate, leafy, irregular silhouette. Entire clump fits inside square frame with just a tiny bit of clearance from edges, facing camera, no trunk, no wood, no pots, no background, no outline, no border. Varied natural emerald and olive greens, soft overhead light from top, dark center lower portion. A photorealistic foliage asset. No shadows outside foliage.
```

### Cloud panorama

[sky.webp](../docs/palace/art/sky.webp)

```text
Use case: photorealistic-natural. A super wide 2:1 equirectangular panoramic SKY TEXTURE, full bleed borderless IMAX photograph of the spectacular, delicate clouds of a sunrise high above a tropical ocean. ONLY SKY. The entire bottom edge is a creamy pale peach hazy horizon, completely clear of any other detail, so the horizon itself is outside the bottom of the image. NO SEA NO WATER, NO GROUND, no land, no objects or birds. From bottom to top: thin luminous glowing gold and peach mist, hazy distant banks of cumulus above it, pastel orange pink sunlit clouds in the lower third, trailing real wisps and streaks of light apricot mid-level clouds against beautiful blue sky higher up, all the way to blue deep clear zenith at the very top. The sunlight is strongest about 1/4 from the left edge, but NO sun disk. Wide open expanse, realistic scale and extremely fine cloud details, golden hour high above the warm south Pacific. Natural, subtle, cinematic and breathtakingly photorealistic. No text no lines no graphics.
```
