package com.jiemei.diagnostics;

import com.android.build.api.instrumentation.AsmClassVisitorFactory;
import com.android.build.api.instrumentation.ClassContext;
import com.android.build.api.instrumentation.ClassData;
import com.android.build.api.instrumentation.InstrumentationParameters;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.Label;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.Type;
import org.objectweb.asm.commons.AdviceAdapter;
import org.objectweb.asm.commons.Method;

/** Observe the ORIGINAL explicit receiver and posting path, without replacing either. */
public abstract class CheckoutTraceFactory
        implements AsmClassVisitorFactory<InstrumentationParameters.None> {
    private static final String PREFIX = "com.dexterous.flutterlocalnotifications.";
    private static final String RECEIVER = PREFIX + "ScheduledNotificationReceiver";
    private static final String PLUGIN = PREFIX + "FlutterLocalNotificationsPlugin";
    private static final Type LOGGER = Type.getObjectType("com/jiemei/hualushui/CheckoutDeliveryLog");
    private static final String CONTEXT = "Landroid/content/Context;";
    private static final String DETAILS =
            "Lcom/dexterous/flutterlocalnotifications/models/NotificationDetails;";

    @Override
    public boolean isInstrumentable(ClassData data) {
        return RECEIVER.equals(data.getClassName()) || PLUGIN.equals(data.getClassName());
    }

    @Override
    public ClassVisitor createClassVisitor(ClassContext context, ClassVisitor next) {
        return visitor(context.getCurrentClassData().getClassName(), next);
    }

    public static ClassVisitor visitor(String className, ClassVisitor next) {
        boolean receiver = RECEIVER.equals(className);
        String name = receiver ? "onReceive" : "showNotification";
        String input = receiver ? "Landroid/content/Intent;" : DETAILS;
        String descriptor = "(" + CONTEXT + input + ")V";
        return new ClassVisitor(Opcodes.ASM9, next) {
            boolean found;
            boolean layoutFound;

            @Override
            public MethodVisitor visitMethod(int access, String methodName, String desc,
                                             String signature, String[] exceptions) {
                MethodVisitor original = super.visitMethod(access, methodName, desc, signature, exceptions);
                if (!receiver && "createNotification".equals(methodName) &&
                        ("(" + CONTEXT + DETAILS + ")Landroid/app/Notification;").equals(desc)) {
                    layoutFound = true;
                    return new AdviceAdapter(Opcodes.ASM9, original, access, methodName, desc) {
                        @Override
                        protected void onMethodExit(int opcode) {
                            if (opcode != ARETURN) return;
                            int notification = newLocal(Type.getObjectType("android/app/Notification"));
                            storeLocal(notification);
                            loadArg(0);
                            loadArg(1);
                            loadLocal(notification);
                            invokeStatic(Type.getObjectType("com/jiemei/hualushui/CheckoutNotificationLayout"),
                                    new Method("apply", "(" + CONTEXT + DETAILS +
                                            "Landroid/app/Notification;)Landroid/app/Notification;"));
                        }
                    };
                }
                if (!name.equals(methodName) || !descriptor.equals(desc)) return original;
                found = true;
                return new AdviceAdapter(Opcodes.ASM9, original, access, methodName, desc) {
                    final Label start = new Label();
                    final Label end = new Label();
                    final Label handler = new Label();
                    final String callback = receiver ? "receiver" : "post";

                    private void log(String event, int error) {
                        loadArg(0);
                        loadArg(1);
                        push(event);
                        if (error < 0) visitInsn(ACONST_NULL); else loadLocal(error);
                        invokeStatic(LOGGER, new Method(callback,
                                "(" + CONTEXT + input + "Ljava/lang/String;Ljava/lang/Throwable;)V"));
                    }

                    @Override
                    protected void onMethodEnter() {
                        log(receiver ? "receiver_enter" : "post_begin", -1);
                        mark(start);
                    }

                    @Override
                    protected void onMethodExit(int opcode) {
                        if (opcode == RETURN) log(receiver ? "receiver_returned" : "post_returned", -1);
                    }

                    @Override
                    public void visitMaxs(int maxStack, int maxLocals) {
                        visitTryCatchBlock(start, end, handler, "java/lang/Throwable");
                        mark(end);
                        mark(handler);
                        int error = newLocal(Type.getType(Throwable.class));
                        storeLocal(error);
                        log("native_failed", error);
                        loadLocal(error);
                        // Rethrow the SAME exception, preserving the original plugin behavior.
                        mv.visitInsn(ATHROW);
                        super.visitMaxs(maxStack, maxLocals);
                    }
                };
            }

            @Override
            public void visitEnd() {
                if (!found) throw new IllegalStateException("Checkout trace target changed: " + className);
                if (!receiver && !layoutFound) throw new IllegalStateException("Checkout layout target changed: " + className);
                super.visitEnd();
            }
        };
    }
}
