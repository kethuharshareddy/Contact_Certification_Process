public class ErrorHandler {
    
    public static void logError(String className, String methodName, 
                                String requestBody, String responseBody, 
                                Exception e) {
        
        try {
            Error_Log__c errorLog = new Error_Log__c(
                Class_Name__c = className,
                Method_Name__c = methodName,
                Request_body__c = requestBody != null ? requestBody.abbreviate(131072) : null, // Max 131072 chars
                Request_Response__c = responseBody != null ? responseBody.abbreviate(131072) : null,
                Stack_Trace__c = e != null ? e.getStackTraceString().abbreviate(131072) : null,
                Error_Message__c = e != null ? e.getMessage() : 'Unknown error'
            );
            
            insert errorLog;
            System.debug('Error logged: ' + errorLog.Id);
        } catch(Exception logException) {
            // If error logging fails, at least debug it
            System.debug('Failed to log error: ' + logException.getMessage());
        }
    }
}