.pragma library

function relativeLuminance(c) {
    if (!c || c.r === undefined)
        return 0;
    const linear = v => v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
    return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b);
}

function ratio(a, b) {
    const la = relativeLuminance(a);
    const lb = relativeLuminance(b);
    return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05);
}

function mix(c1, c2, amount) {
    return Qt.rgba(c1.r * (1 - amount) + c2.r * amount, c1.g * (1 - amount) + c2.g * amount, c1.b * (1 - amount) + c2.b * amount, c1.a * (1 - amount) + c2.a * amount);
}

function readableOn(background, candidates, target = 4.5) {
    let best = candidates[0];
    for (const candidate of candidates) {
        const current = ratio(candidate, background);
        if (current >= target)
            return candidate;
        if (current > ratio(best, background))
            best = candidate;
    }
    return best;
}

function worstRatio(color, backgrounds) {
    return Math.min(...backgrounds.map(background => ratio(color, background)));
}

function readableOnAll(backgrounds, candidates, target = 4.5) {
    let best = candidates[0];
    let bestRatio = -1;
    for (const candidate of candidates) {
        const worst = worstRatio(candidate, backgrounds);
        if (worst >= target)
            return candidate;
        if (worst <= bestRatio)
            continue;
        best = candidate;
        bestRatio = worst;
    }
    return best;
}
