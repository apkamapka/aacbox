package pl.akapp.aacbox_native;

/**
 * Zmiana częstotliwości próbkowania w locie (okienkowany sinc z filtrem
 * dolnoprzepustowym, bez „metalicznego” aliasingu). Czysta Java.
 */
final class Resampler {
    interface Output {
        void write(float sample) throws java.io.IOException;
    }

    private static final int ZERO_CROSSINGS = 16;
    private static final int MAX_PHASES = 1024;

    private final int up; // up/down = to/from w najprostszej postaci
    private final int down;
    private final int half; // zasięg filtra po każdej stronie, w próbkach wejścia
    private final int phases;
    private final float[][] table; // [faza][2 * half]

    private float[] buffer = new float[1 << 15];
    private int filled; // ile próbek jest w buforze
    private long bufferStart; // numer pierwszej próbki w buforze (ujemny = cisza przed początkiem)
    private long position; // numer następnej próbki wyjścia
    private long inputCount;

    Resampler(int from, int to) {
        int divisor = gcd(from, to);
        up = to / divisor;
        down = from / divisor;
        double cutoff = from == to ? 1.0 : 0.94 * Math.min(1.0, (double) to / from);
        half = (int) Math.ceil(ZERO_CROSSINGS / cutoff);
        phases = Math.min(up, MAX_PHASES);
        table = new float[phases][];
        if (from != to) {
            for (int phase = 0; phase < phases; phase++) table[phase] = filter((double) phase / phases, cutoff);
        }
        bufferStart = -half;
        filled = half; // cisza przed pierwszą próbką
    }

    private float[] filter(double fraction, double cutoff) {
        float[] taps = new float[2 * half];
        double sum = 0;
        double[] exact = new double[taps.length];
        for (int i = 0; i < taps.length; i++) {
            // Próbka wejścia o numerze (środek - half + 1 + i).
            double distance = fraction - (i - half + 1);
            double window = Math.abs(distance) >= half ? 0 : 0.5 * (1 + Math.cos(Math.PI * distance / half));
            double x = Math.PI * cutoff * distance;
            exact[i] = window * (Math.abs(x) < 1e-9 ? 1 : Math.sin(x) / x);
            sum += exact[i];
        }
        for (int i = 0; i < taps.length; i++) taps[i] = (float) (exact[i] / sum);
        return taps;
    }

    void push(float[] samples, int count, Output out) throws java.io.IOException {
        inputCount += count;
        append(samples, count);
        drain(out);
    }

    /** Dogrywa końcówkę: tyle próbek, ile wynika z długości wejścia. */
    void finish(Output out) throws java.io.IOException {
        append(new float[half + 1], half + 1);
        long total = (inputCount * up + down - 1) / down;
        while (position < total) out.write(next());
    }

    private void drain(Output out) throws java.io.IOException {
        long available = bufferStart + filled; // pierwsza brakująca próbka
        while (position * down / up + half < available) out.write(next());
    }

    private float next() {
        long scaled = position * down;
        position++;
        long center = scaled / up;
        int base = (int) (center - half + 1 - bufferStart);
        if (up == 1 && down == 1) return buffer[base + half - 1];
        float[] taps = table[phases == up ? (int) (scaled % up) : (int) ((scaled % up) * phases / up)];
        float sum = 0;
        for (int i = 0; i < taps.length; i++) sum += buffer[base + i] * taps[i];
        return sum;
    }

    private void append(float[] samples, int count) {
        // Zostają tylko próbki potrzebne następnej próbce wyjścia.
        long firstNeeded = position * down / up - half + 1;
        int drop = (int) Math.min(filled, Math.max(0, firstNeeded - bufferStart));
        if (filled - drop + count > buffer.length) {
            float[] larger = new float[Math.max(buffer.length * 2, filled - drop + count)];
            System.arraycopy(buffer, drop, larger, 0, filled - drop);
            buffer = larger;
        } else if (drop > 0) {
            System.arraycopy(buffer, drop, buffer, 0, filled - drop);
        }
        filled -= drop;
        bufferStart += drop;
        System.arraycopy(samples, 0, buffer, filled, count);
        filled += count;
    }

    private static int gcd(int a, int b) {
        return b == 0 ? a : gcd(b, a % b);
    }
}
