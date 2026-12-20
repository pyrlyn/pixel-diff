// SPDX-License-Identifier: Apache-2.0
//
// Windows is LLP64, so the host JDK's jni_md.h (LP64, jint is int, jlong is long) must not be
// used for a Windows DLL. These are the widths and calling convention a Windows JVM expects.
#ifndef PIXELDIFF_WIN32_JNI_MD_H
#define PIXELDIFF_WIN32_JNI_MD_H

#ifndef JNIEXPORT
#define JNIEXPORT __declspec(dllexport)
#endif
#ifndef JNIIMPORT
#define JNIIMPORT __declspec(dllimport)
#endif
#ifndef JNICALL
#define JNICALL __stdcall
#endif

typedef long jint;
typedef long long jlong;
typedef signed char jbyte;

#endif
