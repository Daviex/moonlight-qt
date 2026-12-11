.pragma library

// SDL maps physical button positions before applying the profile's swap.
function label(action, family, swapped) {
    if (action === "triggers") return family === "playstation" ? "L2 / R2" : family === "nintendo" ? "ZL / ZR" : "LT / RT"
    if (action === "done") return family === "playstation" ? "R2" : family === "nintendo" ? "ZR" : "RT"
    if (action === "sections") return family === "playstation" ? "L1 / R1" : family === "nintendo" ? "L / R" : "LB / RB"
    var labels = family === "playstation" ? ["×", "○", "□", "△"] : family === "nintendo" ? ["B", "A", "Y", "X"] : ["A", "B", "X", "Y"]
    return action === "confirm" ? labels[swapped ? 1 : 0] : action === "back" ? labels[swapped ? 0 : 1] : labels[swapped ? 3 : 2]
}
