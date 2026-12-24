#if NETFRAMEWORK
namespace System
{
    internal readonly struct Index : IEquatable<Index>
    {
        private readonly int value;

        public Index(int value) : this(value, false) { }

        public Index(int value, bool fromEnd)
        {
            if (value < 0) throw new ArgumentOutOfRangeException(nameof(value));
            this.value = fromEnd ? ~value : value;
        }

        public static Index Start => new Index(0, false);
        public static Index End => new Index(0, true);
        public int Value => value < 0 ? ~value : value;
        public bool IsFromEnd => value < 0;

        public static Index FromStart(int value) => new Index(value, false);
        public static Index FromEnd(int value) => new Index(value, true);

        public int GetOffset(int length)
        {
            if (length < 0) throw new ArgumentOutOfRangeException(nameof(length));
            return IsFromEnd ? length - Value : Value;
        }

        public bool Equals(Index other) => value == other.value;
        public override bool Equals(object? obj) => obj is Index other && Equals(other);
        public override int GetHashCode() => value;
        public override string ToString() => IsFromEnd ? "^" + Value.ToString() : Value.ToString();

        public static implicit operator Index(int value) => FromStart(value);
    }

    internal readonly struct Range : IEquatable<Range>
    {
        public Index Start { get; }
        public Index End { get; }

        public Range(Index start, Index end)
        {
            Start = start;
            End = end;
        }

        public static Range StartAt(Index start) => new Range(start, Index.End);
        public static Range EndAt(Index end) => new Range(Index.Start, end);
        public static Range All => new Range(Index.Start, Index.End);

        public (int Offset, int Length) GetOffsetAndLength(int length)
        {
            if (length < 0) throw new ArgumentOutOfRangeException(nameof(length));
            var start = Start.GetOffset(length);
            var end = End.GetOffset(length);
            if (start > length || end > length || start > end) throw new ArgumentOutOfRangeException(nameof(length));
            return (start, end - start);
        }

        public bool Equals(Range other) => Start.Equals(other.Start) && End.Equals(other.End);
        public override bool Equals(object? obj) => obj is Range other && Equals(other);
        public override int GetHashCode() => Start.GetHashCode() * 31 + End.GetHashCode();
        public override string ToString() => $"{Start}..{End}";
    }
}
#endif
