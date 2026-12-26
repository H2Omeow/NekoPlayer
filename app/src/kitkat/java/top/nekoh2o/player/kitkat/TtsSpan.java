package top.nekoh2o.player.kitkat;

import android.os.Bundle;

/** 对应 5.0 的 TtsSpan：给读屏软件的发音提示，4.4 的读屏软件不认，带着也没有影响。 */
public class TtsSpan {
    public static final String TYPE_VERBATIM = "android.type.verbatim";
    public static final String ARG_VERBATIM = "android.arg.verbatim";
    private final String type;
    private final Bundle args;

    public TtsSpan(String type, Bundle args) {
        this.type = type;
        this.args = args;
    }

    public String getType() {
        return type;
    }

    public Bundle getArgs() {
        return args;
    }

    public static class Builder<C extends Builder<?>> {
        private final String type;
        private final Bundle args = new Bundle();

        public Builder(String type) {
            this.type = type;
        }

        public TtsSpan build() {
            return new TtsSpan(type, args);
        }

        @SuppressWarnings("unchecked")
        public C setStringArgument(String name, String value) {
            args.putString(name, value);
            return (C) this;
        }
    }

    public static class SemioticClassBuilder<C extends SemioticClassBuilder<?>> extends Builder<C> {
        public SemioticClassBuilder(String type) {
            super(type);
        }
    }

    public static class VerbatimBuilder extends SemioticClassBuilder<VerbatimBuilder> {
        public VerbatimBuilder() {
            super(TYPE_VERBATIM);
        }

        public VerbatimBuilder(String verbatim) {
            this();
            setVerbatim(verbatim);
        }

        public VerbatimBuilder setVerbatim(String verbatim) {
            return setStringArgument(ARG_VERBATIM, verbatim);
        }
    }
}
