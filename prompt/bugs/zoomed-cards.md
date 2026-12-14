Prompt: Fix Card Image Zoom & Cropping in Collection Grid

Issue Description

In the "My collection" screen under the "Owned cards" grid, the Morpeko VMAX card image is excessively zoomed in and cropped (object-fit: cover or mismatched aspect ratio), cutting off the top header (HP, card name) and edges of the card. In contrast, standard cards like Cufant and Eldegoss display their full card borders properly within the container.

Task

Update the card grid item component so that all Pokémon card images (including VMAX, Full Art, and cards with varying source image dimensions) fit entirely inside their preview containers without being cropped or zoomed in.

Technical Requirements

Image Scaling (object-fit):

Change the card image scaling behavior from cover (or stretched) to contain (e.g., object-fit: contain in CSS, BoxFit.contain in Flutter, resizeMode="contain" in React Native, or ContentScale.Fit in Jetpack Compose).

Consistent Aspect Ratio:

Enforce a standard Pokémon TCG card aspect ratio (approximately 2.5 : 3.5 or 0.714) on the image container so all cards align uniformly in the 2-column grid.

Background & Padding:

Ensure the card image container has subtle padding or a clean neutral background (matching the light gray card tile surface) so that if a source image has slightly different dimensions, it centers cleanly without awkward stretching or clipping.

Preserve Overlays:

Keep the price badge ($4.50 at top-left) and quantity badge (x1 at top-right) properly positioned over the corners of the card container without obstructing the card's title or HP.

Expected Result

When viewing Morpeko VMAX (and any other VMAX/special cards) in the "Owned cards" grid, the entire card—from the top VMAX/HP banner down to the bottom border—is completely visible, crisp, and aligned with the neighboring cards.