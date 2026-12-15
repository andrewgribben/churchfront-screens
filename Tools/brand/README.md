# Brand seeds

`gcc-brand.json` is Grace Community Church's brand as the library's `brand` setting stores it, taken from the
church's public brand guide (https://grace-community.church/resource/gcc-brand): accent Aqua #00bb95, dark Deep
Grey #1b1a19, light Pale Grey #eeebe8, Greycliff CF Heavy (900) for headings and Medium (500) for body words, and
the guide's neutrals and colour families as named swatches. In each family the guide's three names go to the
lightest, middle and darkest colour; the two between are named Light and Deep after the middle one.

Put it in a library through the connector (the logo is left as it is):

    set_object {kind: "setting", id: "brand", object: {value: <the file's contents>}, replace: true}

or in Edit, Design, Brand, Colours and fonts by hand.
