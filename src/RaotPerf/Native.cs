using System;
using System.IO;
using System.Runtime.InteropServices;

namespace RaotPerf
{
	// Bindings for RaotPerfNative.dll (window message filter, raw input merging, update throttling).
	internal static class Native
	{
		public delegate IntPtr GetGameHwndFn();

		public delegate int HookWndProcFn(IntPtr hwnd);

		public delegate void SetMsgFilterFn(int filter, int cursor);

		public delegate int SetInputMergeFn(int rate);

		[UnmanagedFunctionPointer(CallingConvention.Cdecl, CharSet = CharSet.Ansi)]
		public delegate int ThrottleUpdateFn(string ns, string cls, string method);

		public delegate void SetThrottleFn(int slot, int every);

		public delegate void FrameTickFn();

		public static GetGameHwndFn GetGameHwnd;

		public static HookWndProcFn HookWndProc;

		public static SetMsgFilterFn SetMsgFilter;

		public static SetInputMergeFn SetInputMerge;

		public static ThrottleUpdateFn ThrottleUpdate;

		public static SetThrottleFn SetThrottle;

		public static FrameTickFn FrameTick;

		public static bool Loaded { get; private set; }

		[DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)]
		private static extern IntPtr LoadLibraryW(string path);

		[DllImport("kernel32", CharSet = CharSet.Ansi)]
		private static extern IntPtr GetProcAddress(IntPtr module, string name);

		// Returns null on success, otherwise the reason.
		public static string Load(string path)
		{
			if (!File.Exists(path))
			{
				return "not found: " + path;
			}
			IntPtr module = LoadLibraryW(path);
			if (module == IntPtr.Zero)
			{
				return "could not be loaded (error " + Marshal.GetLastWin32Error() + ")";
			}
			T Get<T>(string name) where T : class
			{
				IntPtr p = GetProcAddress(module, name);
				return (p == IntPtr.Zero) ? null : (Marshal.GetDelegateForFunctionPointer(p, typeof(T)) as T);
			}
			GetGameHwnd = Get<GetGameHwndFn>("RaotPerf_GetGameHwnd");
			HookWndProc = Get<HookWndProcFn>("RaotPerf_HookWndProc");
			SetMsgFilter = Get<SetMsgFilterFn>("RaotPerf_SetMsgFilter");
			SetInputMerge = Get<SetInputMergeFn>("RaotPerf_SetInputMerge");
			ThrottleUpdate = Get<ThrottleUpdateFn>("RaotPerf_ThrottleUpdate");
			SetThrottle = Get<SetThrottleFn>("RaotPerf_SetThrottle");
			FrameTick = Get<FrameTickFn>("RaotPerf_FrameTick");
			Loaded = GetGameHwnd != null && HookWndProc != null && SetMsgFilter != null && SetInputMerge != null
				&& ThrottleUpdate != null && SetThrottle != null && FrameTick != null;
			return Loaded ? null : "is missing functions";
		}
	}
}
