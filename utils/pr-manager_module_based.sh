#!/usr/bin/env bash

# Enhanced Automated PR Review Script
# Supports both new PR creation and existing PR review with custom guidelines

# Enable strict error handling but allow grep to return no matches
# set -e  # Commented out to prevent early exit on non-critical errors

echo "🚀 Enhanced Automated PR Review System (FIXED - No Duplicates)"
echo "================================================================"

# Clear any previous comment tracking to prevent duplicates across runs
declare -A COMMENTED_FILES_LINES

# Azure API helper function for consistent API calls
azure_api_call() {
    local method="$1"
    local endpoint="$2"
    local data="$3"

    local base_url="https://il-app-128/DefaultCollection/Genesis"
    local full_url="${base_url}/${endpoint}?api-version=6.0"

    if [[ "$method" == "POST" ]]; then
        curl -s -X POST \
          -H "Content-Type: application/json" \
          -H "Authorization: Basic $(echo -n ":$AZURE_TOKEN" | base64)" \
          -d "$data" \
          "$full_url"
    else
        curl -s -X "$method" \
          -H "Content-Type: application/json" \
          -H "Authorization: Basic $(echo -n ":$AZURE_TOKEN" | base64)" \
          "$full_url"
    fi
}

# Get file extension filter based on review type
get_file_extensions_filter() {
    case "$CODE_TYPE" in
        "1") # Backend
            echo '\.(java|kt|scala|groovy|gradle|xml|yml|yaml|properties)$'
            ;;
        "2") # Frontend
            echo '\.(ts|tsx|js|jsx|vue|css|scss|sass|less|styl|postcss|html|json)$'
            ;;
        "3") # Test - Fixed and simplified filter
            echo '\.(ts|js|spec\.ts|spec\.js|test\.ts|test\.js|e2e\.ts|e2e\.js|config\.ts|config\.js)$|playwright\.config\.(ts|js)$|jest\.config\.(ts|js)$'
            ;;
        *) # Default - all code files
            echo '\.(java|kt|scala|groovy|ts|tsx|js|jsx|vue|sh|css|scss|html|json|xml|yml|yaml)$'
            ;;
    esac
}

# Validate Azure token and connectivity
validate_azure_connection() {
    if [[ -z "$AZURE_TOKEN" ]]; then
        echo "❌ Error: AZURE_TOKEN environment variable is not set"
        echo "Please set your Azure DevOps Personal Access Token:"
        echo "export AZURE_TOKEN='your-token-here'"
        exit 1
    fi

    # Test connectivity with a simple API call
    echo "🔍 Testing Azure DevOps connectivity..."
    local test_response
    test_response=$(curl -s -o /dev/null -w "%{http_code}" \
      -H "Authorization: Basic $(echo -n ":$AZURE_TOKEN" | base64)" \
      "https://il-app-128/DefaultCollection/Genesis/_apis/git/repositories/genesis-fifa-fi.git?api-version=6.0")

    if [[ "$test_response" != "200" ]]; then
        echo "❌ Error: Failed to connect to Azure DevOps API (HTTP $test_response)"
        echo "Please check:"
        echo "1. Your AZURE_TOKEN is valid and has the correct permissions"
        echo "2. The Azure DevOps URL is accessible: https://il-app-128"
        echo "3. The repository 'genesis-fifa-fi' exists and you have access"
        exit 1
    fi

    echo "✅ Azure DevOps connectivity verified"
}

# Function to analyze code for potential threading issues
analyze_threading_issues() {
    local file="$1"
    echo "🔍 Analyzing threading issues in $file..."

    # Check thread safety patterns
    echo "Checking thread safety patterns..."
    grep -n "synchronized\|volatile\|Lock\|Semaphore\|ThreadPool\|concurrent\|AtomicInteger\|AtomicBoolean\|ConcurrentHashMap" "$file" || true

    # Check for potential thread-unsafe patterns
    echo "Checking thread-unsafe patterns..."
    grep -n "HashMap\|ArrayList\|HashSet\|SimpleDateFormat\|Calendar\|StringBuilder" "$file" || true

    # Check for static mutable state
    echo "Checking static mutable fields..."
    grep -n "static.*=\|static.*final.*=" "$file" || true

    # Check for synchronized blocks and methods
    echo "Checking synchronization blocks..."
    grep -n "synchronized.*{\|synchronized.*(\|ReentrantLock\|ReadWriteLock" "$file" || true
}

# Function to check for potential race conditions
analyze_race_conditions() {
    local file="$1"
    echo "⚡ Checking race conditions in $file..."

    # Check state access patterns
    echo "Checking state access patterns..."
    grep -n "if.*==\|while.*==\|getAndSet\|compareAndSet\|\.get()\|\.set()" "$file" || true

    # Check async operations
    echo "Checking async operations..."
    grep -n "CompletableFuture\|Future\|Promise\|async\|await\|parallel\|subscribe" "$file" || true

    # Check resource initialization
    echo "Checking resource initialization..."
    grep -n "@PostConstruct\|@Autowired\|@Inject\|@Value\|new.*(" "$file" || true
}

# Enhanced Comment System with Deduplication and Better Suggestions
# =================================================================

# This tracks commented files/lines to prevent duplicates
declare -A COMMENTED_FILES_LINES

# Enhanced comment generation with suggestions
generate_enhanced_comment() {
    local file="$1"
    local line="$2"
    local focus_area="$3"
    local issue_type="$4"
    local issue_description="$5"

    # Create unique key for this file+line+area to prevent duplicates
    local comment_key="${file}:${line}:${focus_area}"

    # Skip if we already commented on this location for this area
    if [[ -n "${COMMENTED_FILES_LINES[$comment_key]}" ]]; then
        echo "     ⏭️  Skipping duplicate comment for $file:$line:$focus_area"
        return 1
    fi

    # Mark this location as commented
    COMMENTED_FILES_LINES[$comment_key]="1"

    # Generate enhanced content with specific suggestions
    local icon=""
    local title=""
    local suggestion=""

    case "$focus_area" in
        "1") # Security
            icon="🔒"
            title="Security Review"
            case "$issue_type" in
                "input_validation")
                    # Check if this is a React/TypeScript file for appropriate suggestions
                    if [[ "$file" == *.tsx ]] || [[ "$file" == *.ts ]] || [[ "$file" == *.jsx ]] || [[ "$file" == *.js ]]; then
                        suggestion="**🛠️ Suggested Implementation for React/TypeScript:**
\`\`\`typescript
// ❌ Unsafe input handling
const UserProfile = ({ userInput }: { userInput: string }) => {
  return <div dangerouslySetInnerHTML={{ __html: userInput }} />;
};

// ✅ Safe input validation and sanitization
import DOMPurify from 'dompurify';
import { z } from 'zod';

const UserInputSchema = z.string().min(1).max(100).regex(/^[a-zA-Z0-9\s]*$/);

const UserProfile: React.FC<{ userInput: string }> = ({ userInput }) => {
  const [sanitizedInput, setSanitizedInput] = useState('');

  useEffect(() => {
    try {
      const validInput = UserInputSchema.parse(userInput);
      setSanitizedInput(DOMPurify.sanitize(validInput));
    } catch (error) {
      console.error('Invalid input:', error);
      setSanitizedInput('');
    }
  }, [userInput]);

  return <div>{sanitizedInput}</div>;
};
\`\`\`
**💡 Why this matters:** Prevents XSS attacks and ensures type-safe input validation in React components."
                    else
                        suggestion="**🛠️ Suggested Implementation:**
\`\`\`java
// For Java - Use validation annotations
@Valid @NotNull String sanitizeInput(@RequestBody String input) {
    return StringEscapeUtils.escapeHtml4(input.trim());
}
\`\`\`
\`\`\`typescript
// For TypeScript - Use validation library
import validator from 'validator';
const clean = validator.escape(userInput);
\`\`\`
**💡 Why this matters:** Prevents XSS attacks and data injection vulnerabilities."
                    fi ;;
                "auth")
                    if [[ "$file" == *.tsx ]] || [[ "$file" == *.ts ]] || [[ "$file" == *.jsx ]] || [[ "$file" == *.js ]]; then
                        suggestion="**🛠️ Suggested Implementation for React/TypeScript:**
\`\`\`typescript
// ❌ Insecure route protection
const AdminPanel = () => {
  return <div>Admin content visible to everyone!</div>;
};

// ✅ Proper authentication and authorization
interface User {
  id: string;
  role: 'admin' | 'user' | 'guest';
  permissions: string[];
}

const useAuth = () => {
  const [user, setUser] = useState<User | null>(null);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    const verifyToken = async () => {
      try {
        const token = localStorage.getItem('authToken');
        if (!token) throw new Error('No token');

        const response = await fetch('/api/verify', {
          headers: { Authorization: \`Bearer \${token}\` }
        });

        if (!response.ok) throw new Error('Invalid token');

        const userData = await response.json();
        setUser(userData);
      } catch (error) {
        setUser(null);
      } finally {
        setLoading(false);
      }
    };

    verifyToken();
  }, []);

  return { user, loading };
};

const ProtectedRoute: React.FC<{
  children: React.ReactNode;
  requiredRole?: string;
}> = ({ children, requiredRole }) => {
  const { user, loading } = useAuth();

  if (loading) return <div>Loading...</div>;
  if (!user) return <Navigate to=\"/login\" />;
  if (requiredRole && user.role !== requiredRole) {
    return <div>Access denied</div>;
  }

  return <>{children}</>;
};

const AdminPanel = () => (
  <ProtectedRoute requiredRole=\"admin\">
    <div>Secure admin content</div>
  </ProtectedRoute>
);
\`\`\`
**💡 Why this matters:** Ensures only authenticated and authorized users can access protected React components."
                    else
                        suggestion="**🛠️ Suggested Implementation:**
\`\`\`java
@PreAuthorize(\"hasRole('USER')\")
@Secured(\"ROLE_USER\")
@GetMapping(\"/api/users/{id}\")
public ResponseEntity<User> getUser(@PathVariable Long id) {
    // Implementation here
}
\`\`\`
**💡 Why this matters:** Ensures only authorized users can access sensitive resources."
                    fi ;;
                *)
                    if [[ "$file" == *.tsx ]] || [[ "$file" == *.ts ]] || [[ "$file" == *.jsx ]] || [[ "$file" == *.js ]]; then
                        suggestion="**🛠️ Suggested Actions for React/TypeScript:**
• Use TypeScript schemas (Zod, Yup) for input validation
• Sanitize user inputs with libraries like DOMPurify
• Implement proper authentication context and protected routes
• Avoid dangerouslySetInnerHTML without sanitization
• Use HTTPS and secure cookie settings
• Implement Content Security Policy (CSP) headers
**💡 Why this matters:** Protects React applications against common web vulnerabilities."
                    else
                        suggestion="**🛠️ Suggested Actions:**
• Implement input validation for all user inputs
• Use parameterized queries for database operations
• Apply proper authentication and authorization checks
• Sanitize data before processing or display
**💡 Why this matters:** Protects against common security vulnerabilities."
                    fi ;;
            esac
            ;;
        "2") # Code Quality
            icon="📊"
            title="Code Quality"
            case "$issue_type" in
                "naming")
                    if [[ "$file" == *.tsx ]] || [[ "$file" == *.ts ]] || [[ "$file" == *.jsx ]] || [[ "$file" == *.js ]]; then
                        suggestion="**🛠️ Suggested Implementation for React/TypeScript:**
\`\`\`typescript
// ❌ Poor naming conventions
const c = () => {
  const d = getData();
  const u = d.users;
  return <div>{u.map(x => <span>{x.n}</span>)}</div>;
};

// ✅ Clear, descriptive naming
interface User {
  id: string;
  name: string;
  email: string;
}

interface UserListProps {
  users: User[];
  onUserSelect: (userId: string) => void;
}

const UserListComponent: React.FC<UserListProps> = ({
  users,
  onUserSelect
}) => {
  const handleUserClick = useCallback((userId: string) => {
    onUserSelect(userId);
  }, [onUserSelect]);

  return (
    <div className=\"user-list\">
      {users.map(user => (
        <UserCard
          key={user.id}
          user={user}
          onClick={() => handleUserClick(user.id)}
        />
      ))}
    </div>
  );
};

// Custom hook with descriptive name
const useUserData = (userId: string) => {
  const [userData, setUserData] = useState<User | null>(null);
  const [isLoading, setIsLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  // Implementation...

  return { userData, isLoading, error };
};
\`\`\`
**💡 Why this matters:** Clear names make React components self-documenting and easier to maintain."
                    else
                        suggestion="**🛠️ Suggested Implementation:**
\`\`\`java
// ❌ Vague naming
public User getUser() { }
public List<String> getData() { }

// ✅ Descriptive naming
public User getUserById(Long userId) { }
public List<String> getActiveUserEmails() { }
\`\`\`
**💡 Why this matters:** Clear names make code self-documenting and easier to maintain."
                    fi ;;
                "complexity")
                    if [[ "$file" == *.tsx ]] || [[ "$file" == *.ts ]] || [[ "$file" == *.jsx ]] || [[ "$file" == *.js ]]; then
                        suggestion="**🛠️ Suggested Implementation for React/TypeScript:**
\`\`\`typescript
// ❌ Complex component with multiple responsibilities
const UserDashboard = () => {
  const [users, setUsers] = useState([]);
  const [loading, setLoading] = useState(false);
  const [filter, setFilter] = useState('');
  const [sortBy, setSortBy] = useState('name');
  const [showModal, setShowModal] = useState(false);

  const fetchUsers = async () => {
    // 20+ lines of fetch logic
  };

  const handleSort = (field) => {
    // 15+ lines of sorting logic
  };

  const validateUser = (user) => {
    // 25+ lines of validation
  };

  const renderUserRow = (user) => {
    // 30+ lines of rendering logic
  };

  // 100+ lines total with mixed concerns
  return <div>...</div>;
};

// ✅ Extracted into focused, single-responsibility components
const useUserManagement = () => {
  const [users, setUsers] = useState<User[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const fetchUsers = useCallback(async () => {
    setLoading(true);
    try {
      const response = await userService.getUsers();
      setUsers(response.data);
    } catch (err) {
      setError(err.message);
    } finally {
      setLoading(false);
    }
  }, []);

  return { users, loading, error, fetchUsers };
};

const useUserFiltering = (users: User[]) => {
  const [filter, setFilter] = useState('');
  const [sortBy, setSortBy] = useState<keyof User>('name');

  const filteredUsers = useMemo(() => {
    return users
      .filter(user => user.name.toLowerCase().includes(filter.toLowerCase()))
      .sort((a, b) => a[sortBy].localeCompare(b[sortBy]));
  }, [users, filter, sortBy]);

  return { filteredUsers, filter, setFilter, sortBy, setSortBy };
};

const UserDashboard: React.FC = () => {
  const { users, loading, error } = useUserManagement();
  const { filteredUsers, filter, setFilter } = useUserFiltering(users);

  if (loading) return <LoadingSpinner />;
  if (error) return <ErrorMessage message={error} />;

  return (
    <div className=\"user-dashboard\">
      <UserFilter value={filter} onChange={setFilter} />
      <UserList users={filteredUsers} />
    </div>
  );
};
\`\`\`
**💡 Why this matters:** Smaller, focused components are easier to test, debug, and reuse."
                    else
                        suggestion="**🛠️ Suggested Implementation:**
\`\`\`java
// ❌ Complex method (too many responsibilities)
public void processUser(User user) {
    // 50+ lines of validation, processing, saving, emailing
}

// ✅ Extracted methods (single responsibility)
public void processUser(User user) {
    validateUser(user);
    enrichUserProfile(user);
    saveToDatabase(user);
    sendWelcomeEmail(user);
}
\`\`\`
**💡 Why this matters:** Smaller methods are easier to test, debug, and understand."
                    fi ;;
                *)
                    if [[ "$file" == *.tsx ]] || [[ "$file" == *.ts ]] || [[ "$file" == *.jsx ]] || [[ "$file" == *.js ]]; then
                        suggestion="**🛠️ Suggested Actions for React/TypeScript:**
• Use descriptive component and function names (PascalCase for components, camelCase for functions)
• Extract complex components into smaller, focused ones
• Follow React naming conventions (use 'handle' prefix for event handlers)
• Use TypeScript interfaces for prop definitions
• Implement proper error boundaries and loading states
• Use custom hooks to extract reusable logic
**💡 Why this matters:** Improves React code readability and maintainability."
                    else
                        suggestion="**🛠️ Suggested Actions:**
• Use descriptive variable and method names
• Extract complex methods into smaller, focused functions
• Follow established coding conventions (camelCase, PascalCase)
• Remove code duplication through utility functions
**💡 Why this matters:** Improves code readability and maintainability."
                    fi ;;
            esac
            ;;
        "3") # Performance
            icon="⚡"
            title="Performance"
            case "$issue_type" in
                "n_plus_one")
                    suggestion="**🛠️ Suggested Implementation:**
\`\`\`java
// ❌ N+1 Query Problem
for (User user : users) {
    List<Order> orders = orderRepository.findByUserId(user.getId()); // N queries!
}

// ✅ Batch Loading Solution
@EntityGraph(attributePaths = {\"orders\"})
List<User> findAllUsersWithOrders();

// Or use @BatchSize
@BatchSize(size = 25)
@OneToMany(mappedBy = \"user\")
private Set<Order> orders;
\`\`\`
**💡 Why this matters:** Reduces database calls from N+1 to just 1-2 queries." ;;
                "memory_leak")
                    suggestion="**🛠️ Suggested Implementation:**
\`\`\`java
// ❌ Resource leak risk
Connection conn = getConnection();
PreparedStatement ps = conn.prepareStatement(sql);
// If exception occurs here, resources not closed!

// ✅ Try-with-resources (automatic cleanup)
try (Connection conn = getConnection();
     PreparedStatement ps = conn.prepareStatement(sql)) {
    // Use resources here
} // Automatically closed, even on exceptions
\`\`\`
**💡 Why this matters:** Prevents memory leaks and resource exhaustion." ;;
                "async")
                    suggestion="**🛠️ Suggested Implementation:**
\`\`\`typescript
// ❌ Nested callbacks (callback hell)
fetchUser(id, (user) => {
    fetchOrders(user.id, (orders) => {
        processOrders(orders, (result) => {
            // deeply nested...
        });
    });
});

// ✅ Modern async/await pattern
const processUserData = async (id: number): Promise<ProcessResult> => {
    try {
        const user = await fetchUser(id);
        const orders = await fetchOrders(user.id);
        return await processOrders(orders);
    } catch (error) {
        console.error('Processing failed:', error);
        throw error;
    }
};
\`\`\`
**💡 Why this matters:** Improves code readability and error handling." ;;
                *)
                    suggestion="**🛠️ Suggested Actions:**
• Use efficient algorithms and data structures
• Implement proper resource management (try-with-resources)
• Consider async patterns for I/O operations
• Add caching for expensive computations
**💡 Why this matters:** Improves application response time and resource usage." ;;
            esac
            ;;
        "4") # Testing
            icon="🧪"
            title="Testing"
            case "$issue_type" in
                "missing_tests")
                    # Check if this is a React/TypeScript file for appropriate suggestions
                    if [[ "$file" == *.tsx ]] || [[ "$file" == *.ts ]] || [[ "$file" == *.jsx ]] || [[ "$file" == *.js ]]; then
                        suggestion="**🛠️ Suggested Implementation for React/TypeScript Testing:**
\`\`\`typescript
// ✅ React Testing Library with proper test structure (based on your choosePortSlot.test.tsx)
import React from 'react';
import { render, screen, fireEvent } from '@testing-library/react';
import '@testing-library/jest-dom/extend-expect';
import { EUChoosePortSlot } from '../../../../../src/components/common/choosePortSlot';

// Mock the functions at top level
const mockUpdateCassetteConfig = jest.fn();
const mockCassetteSlotMap = jest.fn();
const mockOnUnloadClick = jest.fn();

describe('EUChoosePortSlot Component', () => {
  const choosePortOptions = [
    {
      id: 1,
      optionHeading: 'Port A',
      optionSubHeading: 'Carrier A',
      otherSubHeading: 'Status Loaded',
    },
    {
      id: 2,
      optionHeading: 'Port B',
      optionSubHeading: 'Carrier B',
      otherSubHeading: 'N/A',
    },
  ];

  const cassetteConfigData = [
    {
      portname: 'Carrier A',
      portLetter: 'A',
      portNum: 1,
      status: 'Status Loaded',
      slotDetails: [
        { id: '1', value: 'Empty' },
        { id: '2', value: 'Occupied' },
      ],
      isClampedAndDocked: true,
      isExist: true,
    },
  ];

  beforeEach(() => {
    jest.clearAllMocks();
  });

  it('should render port options correctly', () => {
    render(
      <EUChoosePortSlot
        choosePortOptions={choosePortOptions}
        cassetteConfigData={cassetteConfigData}
        updateCassetteConfig={mockUpdateCassetteConfig}
        onUnloadClick={mockOnUnloadClick}
        cassetteSlotMap={mockCassetteSlotMap}
      />
    );

    expect(screen.getByText('Port A')).toBeInTheDocument();
    expect(screen.getByText('Carrier A')).toBeInTheDocument();
    expect(screen.getByText('Status Loaded')).toBeInTheDocument();
  });

  it('should handle port selection click', () => {
    render(
      <EUChoosePortSlot
        choosePortOptions={choosePortOptions}
        cassetteConfigData={cassetteConfigData}
        updateCassetteConfig={mockUpdateCassetteConfig}
        onUnloadClick={mockOnUnloadClick}
        cassetteSlotMap={mockCassetteSlotMap}
      />
    );

    const portOption = screen.getByText('Port A');
    fireEvent.click(portOption);

    expect(mockUpdateCassetteConfig).toHaveBeenCalledWith(
      expect.objectContaining({
        portLetter: 'A',
        portNum: 1,
      })
    );
  });

  it('should call onUnloadClick when unload button is clicked', () => {
    render(
      <EUChoosePortSlot
        choosePortOptions={choosePortOptions}
        cassetteConfigData={cassetteConfigData}
        updateCassetteConfig={mockUpdateCassetteConfig}
        onUnloadClick={mockOnUnloadClick}
        cassetteSlotMap={mockCassetteSlotMap}
      />
    );

    const unloadButton = screen.getByRole('button', { name: /unload/i });
    fireEvent.click(unloadButton);

    expect(mockOnUnloadClick).toHaveBeenCalledTimes(1);
  });

  it('should disable unload when cassette is not docked', () => {
    const notDockedData = [
      {
        ...cassetteConfigData[0],
        isClampedAndDocked: false,
      },
    ];

    render(
      <EUChoosePortSlot
        choosePortOptions={choosePortOptions}
        cassetteConfigData={notDockedData}
        updateCassetteConfig={mockUpdateCassetteConfig}
        onUnloadClick={mockOnUnloadClick}
        cassetteSlotMap={mockCassetteSlotMap}
      />
    );

    const unloadButton = screen.getByRole('button', { name: /unload/i });
    expect(unloadButton).toBeDisabled();
  });
});
\`\`\`

**🧪 Key Testing Best Practices Applied:**
• Use **describe** and **it** blocks (no @Test annotations)
• **Mock functions** declared at the top level
• **beforeEach()** for cleanup between tests
• **fireEvent** for user interactions
• **expect().toBeInTheDocument()** for DOM assertions
• **expect().toHaveBeenCalledWith()** for function call verification
• **Test both enabled and disabled states** based on props"
                    else
                        suggestion="**🛠️ Suggested Implementation:**
\`\`\`java
@Test
public void shouldReturnUserWhenValidId() {
    // Given (Arrange)
    Long userId = 1L;
    User expectedUser = User.builder()
        .id(userId)
        .email(\"test@example.com\")
        .build();
    when(userRepository.findById(userId)).thenReturn(Optional.of(expectedUser));

    // When (Act)
    User actualUser = userService.getUserById(userId);

    // Then (Assert)
    assertThat(actualUser).isEqualTo(expectedUser);
    verify(userRepository).findById(userId);
}

@Test
public void shouldThrowExceptionWhenUserNotFound() {
    // Test edge cases and error scenarios
    when(userRepository.findById(999L)).thenReturn(Optional.empty());

    assertThrows(UserNotFoundException.class,
        () -> userService.getUserById(999L));
}
\`\`\`
**💡 Why this matters:** Prevents bugs and ensures code works as expected."
                    fi ;;
                "mock_usage")
                    if [[ "$file" == *.tsx ]] || [[ "$file" == *.ts ]] || [[ "$file" == *.jsx ]] || [[ "$file" == *.js ]]; then
                        suggestion="**🛠️ Suggested Implementation for React/TypeScript Mocking:**
\`\`\`typescript
// ✅ Proper mocking strategies for React components
import { jest } from '@jest/globals';

// Mock external dependencies at module level
jest.mock('../hooks/usePortData', () => ({
  usePortData: jest.fn(),
}));

jest.mock('../services/cassetteService', () => ({
  updateCassetteConfig: jest.fn(),
  getCassetteSlotMap: jest.fn(),
}));

describe('EUChoosePortSlot Component', () => {
  // Mock functions with proper typing
  const mockUsePortData = usePortData as jest.MockedFunction<typeof usePortData>;
  const mockUpdateCassetteConfig = updateCassetteConfig as jest.MockedFunction<typeof updateCassetteConfig>;

  beforeEach(() => {
    // Reset mocks before each test
    jest.clearAllMocks();

    // Setup default mock implementations
    mockUsePortData.mockReturnValue({
      data: mockPortData,
      loading: false,
      error: null,
    });

    mockUpdateCassetteConfig.mockResolvedValue({
      success: true,
      data: mockUpdatedConfig,
    });
  });

  it('should handle API success response', async () => {
    // Arrange - Mock successful API response
    mockUpdateCassetteConfig.mockResolvedValueOnce({
      success: true,
      message: 'Configuration updated successfully',
    });

    render(<EUChoosePortSlot {...defaultProps} />);

    // Act
    const updateButton = screen.getByRole('button', { name: /update/i });
    await userEvent.click(updateButton);

    // Assert
    await waitFor(() => {
      expect(mockUpdateCassetteConfig).toHaveBeenCalledWith(
        expect.objectContaining({
          portLetter: 'A',
          portNum: 1,
        })
      );
    });

    expect(screen.getByText(/updated successfully/i)).toBeInTheDocument();
  });

  it('should handle API error response', async () => {
    // Arrange - Mock API error
    const mockError = new Error('Network error');
    mockUpdateCassetteConfig.mockRejectedValueOnce(mockError);

    render(<EUChoosePortSlot {...defaultProps} />);

    // Act
    const updateButton = screen.getByRole('button', { name: /update/i });
    await userEvent.click(updateButton);

    // Assert
    await waitFor(() => {
      expect(screen.getByText(/error occurred/i)).toBeInTheDocument();
    });
  });

  it('should mock custom hooks correctly', () => {
    // Arrange - Mock hook return values
    mockUsePortData.mockReturnValue({
      data: [],
      loading: true,
      error: null,
    });

    // Act
    render(<EUChoosePortSlot {...defaultProps} />);

    // Assert
    expect(screen.getByTestId('loading-spinner')).toBeInTheDocument();
    expect(mockUsePortData).toHaveBeenCalledTimes(1);
  });
});

// Example: Mocking React Router
jest.mock('react-router-dom', () => ({
  ...jest.requireActual('react-router-dom'),
  useNavigate: () => jest.fn(),
  useParams: () => ({ portId: '123' }),
}));

// Example: Mocking Context
const mockContextValue = {
  currentUser: { id: 1, name: 'Test User' },
  updateUser: jest.fn(),
};

const renderWithContext = (component: React.ReactElement) => {
  return render(
    <UserContext.Provider value={mockContextValue}>
      {component}
    </UserContext.Provider>
  );
};
\`\`\`
**💡 Why this matters:** Isolates component tests and ensures predictable, fast test execution."
                    else
                        suggestion="**🛠️ Suggested Implementation:**
\`\`\`java
@ExtendWith(MockitoExtension.class)
class UserServiceTest {

    @Mock
    private UserRepository userRepository;

    @InjectMocks
    private UserService userService;

    @Test
    public void testUserRetrieval() {
        // Setup mock behavior
        when(userRepository.findById(1L)).thenReturn(Optional.of(createTestUser()));

        // Execute test
        User result = userService.getUserById(1L);

        // Verify interactions
        verify(userRepository, times(1)).findById(1L);
        assertThat(result).isNotNull();
    }

    private User createTestUser() {
        return User.builder().id(1L).email(\"test@example.com\").build();
    }
}
\`\`\`
**💡 Why this matters:** Isolates unit tests and makes them fast and reliable."
                    fi ;;
                "test_data")
                    if [[ "$file" == *.tsx ]] || [[ "$file" == *.ts ]] || [[ "$file" == *.jsx ]] || [[ "$file" == *.js ]]; then
                        suggestion="**🛠️ Suggested Implementation for React/TypeScript Test Data:**
\`\`\`typescript
// ✅ Test Data Builder pattern for React components
interface PortOption {
  id: number;
  optionHeading: string;
  optionSubHeading: string;
  otherSubHeading: string;
}

interface CassetteConfig {
  portname: string;
  portLetter: string;
  portNum: number;
  status: string;
  slotDetails: Array<{ id: string; value: string }>;
  isClampedAndDocked: boolean;
  isExist: boolean;
}

class PortOptionBuilder {
  private data: PortOption = {
    id: 1,
    optionHeading: 'Default Port',
    optionSubHeading: 'Default Carrier',
    otherSubHeading: 'Default Status',
  };

  withId(id: number): PortOptionBuilder {
    this.data.id = id;
    return this;
  }

  withHeading(heading: string): PortOptionBuilder {
    this.data.optionHeading = heading;
    return this;
  }

  withSubHeading(subHeading: string): PortOptionBuilder {
    this.data.optionSubHeading = subHeading;
    return this;
  }

  withStatus(status: string): PortOptionBuilder {
    this.data.otherSubHeading = status;
    return this;
  }

  build(): PortOption {
    return { ...this.data };
  }
}

class CassetteConfigBuilder {
  private data: CassetteConfig = {
    portname: 'Default Carrier',
    portLetter: 'A',
    portNum: 1,
    status: 'Default Status',
    slotDetails: [
      { id: '1', value: 'Empty' },
      { id: '2', value: 'Empty' },
    ],
    isClampedAndDocked: true,
    isExist: true,
  };

  withPortName(name: string): CassetteConfigBuilder {
    this.data.portname = name;
    return this;
  }

  withPortLetter(letter: string): CassetteConfigBuilder {
    this.data.portLetter = letter;
    return this;
  }

  withDockingStatus(isDocked: boolean): CassetteConfigBuilder {
    this.data.isClampedAndDocked = isDocked;
    return this;
  }

  withSlots(slots: Array<{ id: string; value: string }>): CassetteConfigBuilder {
    this.data.slotDetails = slots;
    return this;
  }

  withStatus(status: string): CassetteConfigBuilder {
    this.data.status = status;
    return this;
  }

  build(): CassetteConfig {
    return { ...this.data };
  }
}

// Usage in tests
describe('EUChoosePortSlot Component', () => {
  it('should display port with loaded status', () => {
    const portOption = new PortOptionBuilder()
      .withId(1)
      .withHeading('Port A')
      .withSubHeading('Carrier A')
      .withStatus('Status Loaded')
      .build();

    const cassetteConfig = new CassetteConfigBuilder()
      .withPortName('Carrier A')
      .withPortLetter('A')
      .withDockingStatus(true)
      .withStatus('Status Loaded')
      .build();

    render(
      <EUChoosePortSlot
        choosePortOptions={[portOption]}
        cassetteConfigData={[cassetteConfig]}
        {...mockHandlers}
      />
    );

    expect(screen.getByText('Port A')).toBeInTheDocument();
    expect(screen.getByText('Status Loaded')).toBeInTheDocument();
  });

  it('should handle empty cassette scenario', () => {
    const emptyPortOption = new PortOptionBuilder()
      .withStatus('N/A')
      .build();

    const emptyCassetteConfig = new CassetteConfigBuilder()
      .withDockingStatus(false)
      .withSlots([
        { id: '1', value: 'Empty' },
        { id: '2', value: 'Empty' },
      ])
      .build();

    render(
      <EUChoosePortSlot
        choosePortOptions={[emptyPortOption]}
        cassetteConfigData={[emptyCassetteConfig]}
        {...mockHandlers}
      />
    );

    expect(screen.getByText('N/A')).toBeInTheDocument();
  });
});

// Factory functions for common test scenarios
export const TestDataFactory = {
  createLoadedPort: (): PortOption =>
    new PortOptionBuilder()
      .withStatus('Status Loaded')
      .withDockingStatus(true)
      .build(),

  createEmptyPort: (): PortOption =>
    new PortOptionBuilder()
      .withStatus('N/A')
      .withDockingStatus(false)
      .build(),

  createMultipleSlots: (count: number): Array<{ id: string; value: string }> =>
    Array.from({ length: count }, (_, i) => ({
      id: \`\${i + 1}\`,
      value: i % 2 === 0 ? 'Empty' : 'Occupied',
    })),
};
\`\`\`
**💡 Why this matters:** Makes tests more readable, maintainable, and reduces test data duplication."
                    else
                        suggestion="**🛠️ Suggested Implementation:**
\`\`\`java
// Use Test Data Builder pattern
public class UserTestDataBuilder {
    private String email = \"default@example.com\";
    private String name = \"Default User\";

    public UserTestDataBuilder withEmail(String email) {
        this.email = email;
        return this;
    }

    public UserTestDataBuilder withName(String name) {
        this.name = name;
        return this;
    }

    public User build() {
        return User.builder()
            .email(email)
            .name(name)
            .build();
    }
}

// Usage in tests
@Test
public void testEmailValidation() {
    User user = new UserTestDataBuilder()
        .withEmail(\"invalid-email\")
        .build();
    // Test validation logic
}
\`\`\`
**💡 Why this matters:** Makes tests more readable and maintainable."
                    fi ;;
                *)
                    if [[ "$file" == *.tsx ]] || [[ "$file" == *.ts ]] || [[ "$file" == *.jsx ]] || [[ "$file" == *.js ]]; then
                        suggestion="**🛠️ Suggested Actions for React/TypeScript Testing:**
• Add **component tests** for all React components using React Testing Library
• Test both **happy path and error scenarios** with proper mocking
• Use **userEvent** for realistic user interactions instead of fireEvent
• Implement **accessibility testing** with proper ARIA labels and roles
• Add **snapshot testing** for UI consistency
• Create **integration tests** for component workflows
• Use **MSW (Mock Service Worker)** for API mocking in integration tests
• Test **custom hooks** separately with @testing-library/react-hooks
**💡 Why this matters:** Ensures React components work correctly and are accessible to all users."
                    else
                        suggestion="**🛠️ Suggested Actions:**
• Add unit tests for all public methods
• Test both happy paths and edge cases
• Use proper mocking to isolate dependencies
• Implement integration tests for critical workflows
**💡 Why this matters:** Ensures code reliability and facilitates refactoring."
                    fi ;;
            esac
            ;;
        "5") # Documentation
            icon="📝"
            title="Documentation"
            case "$issue_type" in
                "missing_javadoc")
                    suggestion="**🛠️ Suggested Implementation:**
\`\`\`java
/**
 * Retrieves a user by their unique identifier.
 *
 * <p>This method performs a database lookup to find the user with the
 * specified ID. It includes validation to ensure the ID is not null
 * and throws appropriate exceptions for error cases.</p>
 *
 * @param userId The unique identifier of the user (must not be null)
 * @return The user object containing all user details
 * @throws UserNotFoundException if no user exists with the given ID
 * @throws IllegalArgumentException if userId is null or negative
 * @throws DataAccessException if database access fails
 *
 * @since 1.0
 * @author Development Team
 *
 * @see User
 * @see UserRepository#findById(Long)
 */
public User getUserById(@NonNull Long userId) throws UserNotFoundException {
    // Implementation here
}
\`\`\`
**💡 Why this matters:** Helps other developers understand how to use your code." ;;
                "api_docs")
                    suggestion="**🛠️ Suggested Implementation:**
\`\`\`java
@RestController
@RequestMapping(\"/api/v1/users\")
@Api(value = \"User Management\", description = \"Operations for managing users\")
public class UserController {

    @ApiOperation(
        value = \"Get user by ID\",
        notes = \"Returns a single user based on the provided ID\",
        response = User.class
    )
    @ApiResponses(value = {
        @ApiResponse(code = 200, message = \"Successfully retrieved user\"),
        @ApiResponse(code = 404, message = \"User not found\"),
        @ApiResponse(code = 400, message = \"Invalid user ID supplied\"),
        @ApiResponse(code = 500, message = \"Internal server error\")
    })
    @GetMapping(\"/{id}\")
    public ResponseEntity<User> getUser(
        @ApiParam(value = \"User ID\", required = true, example = \"1\")
        @PathVariable Long id) {
        // Implementation
    }
}
\`\`\`
**💡 Why this matters:** Generates interactive API documentation for consumers." ;;
                "readme")
                    suggestion="**🛠️ Suggested Implementation:**
\`\`\`markdown
# Project Name

Brief description of what this project does.

## 🚀 Getting Started

### Prerequisites
- Java 17+
- Maven 3.6+
- PostgreSQL 13+

### Installation
\\\`\\\`\\\`bash
git clone <repository-url>
cd project-name
mvn clean install
\\\`\\\`\\\`

### Configuration
Create \\\`application-local.yml\\\`:
\\\`\\\`\\\`yaml
spring:
  datasource:
    url: jdbc:postgresql://localhost:5432/mydb
    username: myuser
    password: mypass
\\\`\\\`\\\`

### Running the Application
\\\`\\\`\\\`bash
mvn spring-boot:run
\\\`\\\`\\\`

## 📚 API Documentation
Visit http://localhost:8080/swagger-ui.html

## 🧪 Running Tests
\\\`\\\`\\\`bash
mvn test
\\\`\\\`\\\`
\`\`\`
**💡 Why this matters:** Helps new team members get started quickly." ;;
                *)
                    suggestion="**🛠️ Suggested Actions:**
• Add comprehensive method documentation with examples
• Document complex business logic and algorithms
• Create API documentation for public interfaces
• Update README with setup and usage instructions
**💡 Why this matters:** Reduces onboarding time and maintenance effort." ;;
            esac
            ;;
        "6") # Architecture
            icon="🏗️"
            title="Architecture"
            case "$issue_type" in
                "solid_violation")
                    # Check if this is a React/TypeScript file for appropriate suggestions
                    if [[ "$file" == *.tsx ]] || [[ "$file" == *.ts ]] || [[ "$file" == *.jsx ]] || [[ "$file" == *.js ]]; then
                        suggestion="**🛠️ Suggested Implementation for React/TypeScript SOLID Principles:**
\`\`\`typescript
// ❌ Violation of Single Responsibility Principle
const UserDashboard = () => {
  const [user, setUser] = useState(null);
  const [orders, setOrders] = useState([]);
  const [notifications, setNotifications] = useState([]);

  // Too many responsibilities in one component
  const fetchUser = async () => { /* user fetching logic */ };
  const fetchOrders = async () => { /* order fetching logic */ };
  const sendNotification = async () => { /* notification logic */ };
  const exportData = () => { /* export logic */ };
  const validateForm = () => { /* validation logic */ };

  return (
    <div>
      {/* Rendering everything in one component */}
      <UserProfile user={user} />
      <OrderList orders={orders} />
      <NotificationList notifications={notifications} />
      <ExportButton onClick={exportData} />
    </div>
  );
};

// ✅ Following SOLID principles with proper separation

// Single Responsibility: Each hook has one purpose
interface User {
  id: string;
  name: string;
  email: string;
}

interface UserState {
  user: User | null;
  loading: boolean;
  error: string | null;
}

// Custom hook for user management (Single Responsibility)
const useUser = (): UserState & { fetchUser: () => Promise<void> } => {
  const [state, setState] = useState<UserState>({
    user: null,
    loading: false,
    error: null,
  });

  const fetchUser = useCallback(async () => {
    setState(prev => ({ ...prev, loading: true, error: null }));
    try {
      const user = await userService.getCurrentUser();
      setState(prev => ({ ...prev, user, loading: false }));
    } catch (error) {
      setState(prev => ({
        ...prev,
        error: error.message,
        loading: false
      }));
    }
  }, []);

  return { ...state, fetchUser };
};

// Open/Closed Principle: Extensible notification system
interface NotificationHandler {
  handle(notification: Notification): Promise<void>;
}

class EmailNotificationHandler implements NotificationHandler {
  async handle(notification: Notification): Promise<void> {
    await emailService.send(notification);
  }
}

class PushNotificationHandler implements NotificationHandler {
  async handle(notification: Notification): Promise<void> {
    await pushService.send(notification);
  }
}

// Liskov Substitution Principle: All handlers are interchangeable
const useNotifications = () => {
  const handlers: NotificationHandler[] = [
    new EmailNotificationHandler(),
    new PushNotificationHandler(),
  ];

  const sendNotification = useCallback(async (notification: Notification) => {
    // All handlers follow the same interface
    await Promise.all(handlers.map(handler => handler.handle(notification)));
  }, [handlers]);

  return { sendNotification };
};

// Interface Segregation: Specific interfaces for specific needs
interface UserProfileProps {
  user: User;
  onEdit?: (user: User) => void;
}

interface OrderListProps {
  orders: Order[];
  onOrderSelect?: (order: Order) => void;
}

// Dependency Inversion: Components depend on abstractions
interface DataExporter {
  export(data: any): Promise<void>;
}

class CSVExporter implements DataExporter {
  async export(data: any): Promise<void> {
    // CSV export implementation
  }
}

class PDFExporter implements DataExporter {
  async export(data: any): Promise<void> {
    // PDF export implementation
  }
}

// Component that follows SOLID principles
const UserDashboard: React.FC = () => {
  const { user, loading, error, fetchUser } = useUser();
  const { sendNotification } = useNotifications();

  // Dependency injection via props or context
  const exporter = useContext(ExporterContext); // Or via props

  useEffect(() => {
    fetchUser();
  }, [fetchUser]);

  const handleExport = useCallback(async () => {
    if (user) {
      await exporter.export(user);
      await sendNotification({
        type: 'success',
        message: 'Data exported successfully',
        userId: user.id,
      });
    }
  }, [user, exporter, sendNotification]);

  if (loading) return <LoadingSpinner />;
  if (error) return <ErrorMessage message={error} />;

  return (
    <div className=\"user-dashboard\">
      <UserProfile user={user} />
      <ExportSection onExport={handleExport} />
    </div>
  );
};

// Provider for dependency injection
const ExporterProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const exporter = useMemo(() => new CSVExporter(), []);

  return (
    <ExporterContext.Provider value={exporter}>
      {children}
    </ExporterContext.Provider>
  );
};
\`\`\`

**🏗️ SOLID Principles Applied:**
• **Single Responsibility**: Each hook/component has one clear purpose
• **Open/Closed**: Notification system extensible without modification
• **Liskov Substitution**: All notification handlers are interchangeable
• **Interface Segregation**: Specific props interfaces for each component
• **Dependency Inversion**: Components depend on abstractions, not concrete implementations

**💡 Why this matters:** Creates maintainable, testable, and scalable React architecture."
                    else
                        suggestion="**🛠️ Suggested Implementation:**
\`\`\`java
// ❌ Tight coupling - direct instantiation
public class OrderService {
    public void processOrder(Order order) {
        EmailService emailService = new EmailService();  // Tight coupling!
        PaymentProcessor processor = new PaymentProcessor();  // Tight coupling!

        emailService.sendConfirmation(order);
        processor.processPayment(order.getPayment());
    }
}

// ✅ Loose coupling with dependency injection
@Service
public class OrderService {
    private final EmailService emailService;
    private final PaymentProcessor paymentProcessor;
    private final ApplicationEventPublisher eventPublisher;

    public OrderService(EmailService emailService,
                       PaymentProcessor paymentProcessor,
                       ApplicationEventPublisher eventPublisher) {
        this.emailService = emailService;
        this.paymentProcessor = paymentProcessor;
        this.eventPublisher = eventPublisher;
    }

    public void processOrder(Order order) {
        paymentProcessor.processPayment(order.getPayment());

        // Use events for loose coupling
        eventPublisher.publishEvent(new OrderProcessedEvent(order));
    }

// Event listener handles email (loosely coupled)
@EventListener
public class OrderEmailHandler {
    public void handleOrderProcessed(OrderProcessedEvent event) {
        emailService.sendConfirmation(event.getOrder());
    }
}
\`\`\`
**💡 Why this matters:** Makes components more reusable and easier to test."
                    fi ;;
                "layer_violation")
                    # Check if this is a React/TypeScript file for appropriate suggestions
                    if [[ "$file" == *.tsx ]] || [[ "$file" == *.ts ]] || [[ "$file" == *.jsx ]] || [[ "$file" == *.js ]]; then
                        suggestion="**🛠️ Suggested Implementation for React/TypeScript Layered Architecture:**
\`\`\`typescript
// ❌ Layer violation - Component directly accessing API and business logic
const UserComponent = () => {
  const [users, setUsers] = useState([]);

  const fetchUsers = async () => {
    // Direct API call in component (violates separation)
    const response = await fetch('/api/users');
    const data = await response.json();

    // Business logic in component (should be in service layer)
    const filteredUsers = data.filter(user => user.isActive && user.age > 18);
    const sortedUsers = filteredUsers.sort((a, b) => a.name.localeCompare(b.name));

    setUsers(sortedUsers);
  };

  const deleteUser = async (id: string) => {
    // Direct API manipulation in component
    await fetch(\`/api/users/\${id}\`, { method: 'DELETE' });
    // Direct state manipulation
    setUsers(prev => prev.filter(u => u.id !== id));
  };

  return (
    <div>
      {users.map(user => (
        <div key={user.id}>
          {user.name}
          <button onClick={() => deleteUser(user.id)}>Delete</button>
        </div>
      ))}
    </div>
  );
};

// ✅ Proper layered architecture
/*
React Architecture Layers:
┌─────────────────────┐
│    Components       │ ← UI rendering and user interactions only
├─────────────────────┤
│   Custom Hooks      │ ← Component state and lifecycle management
├─────────────────────┤
│   Services/API      │ ← Business logic and data transformation
├─────────────────────┤
│   Redux/State       │ ← Global state management
├─────────────────────┤
│   HTTP Client       │ ← Network communication
└─────────────────────┘
*/

// API Layer - handles network communication
export const userApiClient = {
  async getUsers(): Promise<UserResponse[]> {
    const response = await httpClient.get('/api/users');
    return response.data;
  },

  async deleteUser(id: string): Promise<void> {
    await httpClient.delete(\`/api/users/\${id}\`);
  },

  async createUser(userData: CreateUserRequest): Promise<User> {
    const response = await httpClient.post('/api/users', userData);
    return response.data;
  },
};

// Service Layer - business logic and data transformation
export const userService = {
  async getActiveUsers(): Promise<User[]> {
    const users = await userApiClient.getUsers();

    // Business logic belongs here
    return users
      .filter(user => user.isActive && user.age >= 18)
      .sort((a, b) => a.name.localeCompare(b.name))
      .map(user => ({
        ...user,
        displayName: \`\${user.firstName} \${user.lastName}\`,
        formattedAge: \`\${user.age} years old\`,
      }));
  },

  async removeUser(id: string): Promise<void> {
    await userApiClient.deleteUser(id);
    // Additional business logic like logging, notifications
    analyticsService.track('user_deleted', { userId: id });
  },
};

// Redux Layer - global state management
const userSlice = createSlice({
  name: 'users',
  initialState: {
    items: [],
    loading: false,
    error: null,
  },
  reducers: {
    setLoading: (state, action) => {
      state.loading = action.payload;
    },
    setUsers: (state, action) => {
      state.items = action.payload;
    },
    removeUser: (state, action) => {
      state.items = state.items.filter(user => user.id !== action.payload);
    },
  },
});

// Custom Hook Layer - manages component state and interactions with services
const useUsers = () => {
  const dispatch = useAppDispatch();
  const { items: users, loading, error } = useAppSelector(state => state.users);

  const fetchUsers = useCallback(async () => {
    dispatch(userSlice.actions.setLoading(true));
    try {
      const users = await userService.getActiveUsers(); // Use service layer
      dispatch(userSlice.actions.setUsers(users));
    } catch (error) {
      dispatch(userSlice.actions.setError(error.message));
    } finally {
      dispatch(userSlice.actions.setLoading(false));
    }
  }, [dispatch]);

  const deleteUser = useCallback(async (id: string) => {
    try {
      await userService.removeUser(id); // Use service layer
      dispatch(userSlice.actions.removeUser(id)); // Update state
    } catch (error) {
      console.error('Failed to delete user:', error);
    }
  }, [dispatch]);

  return { users, loading, error, fetchUsers, deleteUser };
};

// Component Layer - only handles UI rendering and user interactions
const UserComponent: React.FC = () => {
  const { users, loading, error, fetchUsers, deleteUser } = useUsers();

  useEffect(() => {
    fetchUsers(); // Hook handles the complexity
  }, [fetchUsers]);

  if (loading) return <LoadingSpinner />;
  if (error) return <ErrorMessage message={error} />;

  return (
    <div className=\"user-component\">
      {users.map(user => (
        <UserCard
          key={user.id}
          user={user}
          onDelete={() => deleteUser(user.id)}
        />
      ))}
    </div>
  );
};
\`\`\`

**🏗️ Architecture Benefits:**
• **Clear Separation**: Each layer has a single responsibility
• **Testability**: Each layer can be tested independently
• **Maintainability**: Changes in one layer don't affect others
• **Reusability**: Services and hooks can be reused across components

**💡 Why this matters:** Maintains clean architecture and makes the codebase scalable and maintainable."
                    fi ;;
                *)
                    if [[ "$file" == *.tsx ]] || [[ "$file" == *.ts ]] || [[ "$file" == *.jsx ]] || [[ "$file" == *.js ]]; then
                        suggestion="**🛠️ Suggested Actions for React/TypeScript Architecture:**
• Follow **component composition** patterns over inheritance
• Use **custom hooks** to extract and reuse stateful logic
• Implement **Redux** or Context API for global state management
• Create **service layers** for API calls and business logic
• Apply **dependency injection** through props and context
• Use **TypeScript interfaces** for proper type contracts
• Implement **error boundaries** for component error handling
**💡 Why this matters:** Creates maintainable and scalable React architecture."
                    else
                        suggestion="**🛠️ Suggested Actions:**
• Follow SOLID principles in class design
• Maintain proper architectural layers (Controller → Service → Repository)
• Use dependency injection instead of direct instantiation
• Apply appropriate design patterns for your use case
**💡 Why this matters:** Creates maintainable and scalable architecture."
                    fi ;;
            esac
            ;;
    esac

    # Create the enhanced comment with clear issue + suggestion
    local comment_content="$icon **$title**: $issue_description

$suggestion

**Next Steps:**
1. Review the suggested implementation
2. Apply the recommended changes
3. Test the updated code
4. Update related tests if necessary"

    # Create inline comment JSON with proper thread context for correct positioning
    # Azure DevOps expects forward slashes and proper file path format
    local clean_file_path=$(echo "$file" | sed 's|^/||')
    # Try alternative thread context format that's more compatible with Azure DevOps
    # shellcheck disable=SC2155
    local comment_json="{\"comments\":[{\"parentCommentId\":0,\"content\":\"$(echo "$comment_content" | sed 's/"/\\"/g' | sed ':a;N;$!ba;s/\n/\\n/g')\",\"commentType\":1}],\"status\":1,\"threadContext\":{\"filePath\":\"$clean_file_path\",\"rightFileStart\":{\"line\":$line,\"offset\":1},\"rightFileEnd\":{\"line\":$line,\"offset\":1}}}"

    # Post the comment using Azure DevOps API
    local response
    response=$(curl -s -X POST \
      -H "Content-Type: application/json" \
      -H "Authorization: Basic $(echo -n ":$AZURE_TOKEN" | base64)" \
      -d "$comment_json" \
      "https://il-app-128/DefaultCollection/Genesis/_apis/git/repositories/genesis-fifa-fi.git/pullRequests/$PR_ID/threads?api-version=6.0")

    if echo "$response" | grep -q '"id"'; then
        ((COMMENT_COUNT++))
        echo "     ✅ Added enhanced comment at line $line: $title (File: $clean_file_path)"
        return 0
    else
        echo "     ⚠️  Failed to add enhanced comment at line $line: $title (File: $clean_file_path)"
        # Debug: Show partial response for troubleshooting
        echo "     Debug: $(echo "$response" | head -c 200)..."
        return 1
    fi
}

# Smart file analyzer that generates ONE comprehensive comment per file per focus area
analyze_file_comprehensively() {
    local file="$1"
    echo "   🔍 Analyzing file: $file"

    # Apply module-specific filtering based on review type
    if [[ "$CODE_TYPE" == "1" ]]; then
        # Backend code scope - fi-server, fi-applications, portal, platform-simulator, common, and core modules
        if [[ "$file" != *"fi-server"* ]] && [[ "$file" != *"fi-applications"* ]] && [[ "$file" != *"portal"* ]] && [[ "$file" != *"platform-simulator"* ]] && [[ "$file" != *"common"* ]] && [[ "$file" != *"core"* ]]; then
            echo "   ⏭️  Skipping $file - Backend review only covers fi-server, fi-applications, portal, platform-simulator, common, and core modules"
            return 0
        fi
        # Additional exclusion: skip test directories within backend modules
        if [[ "$file" == *"/tests/"* ]] || [[ "$file" == *"/test/"* ]]; then
            echo "   ⏭️  Skipping $file - Test files should be reviewed using Test option, not Backend"
            return 0
        fi
    elif [[ "$CODE_TYPE" == "2" ]]; then
        # Frontend code scope - only fe module
        if [[ "$file" != *"fe/"* ]] && [[ "$file" != *"/fe/"* ]]; then
            echo "   ⏭️  Skipping $file - Frontend review only covers fe module"
            return 0
        fi
    elif [[ "$CODE_TYPE" == "3" ]]; then
        # Test code scope - fi-e2e-tests and fi-server/tests modules
        if [[ "$file" != *"fi-e2e-tests"* ]] && [[ "$file" != *"fi-server"*"/tests"* ]] && [[ "$file" != *"fi-server"*"/test"* ]]; then
            echo "   ⏭️  Skipping $file - Test review only covers fi-e2e-tests and fi-server/tests modules"
            return 0
        fi
    fi

    # Track which focus areas we'll comment on for this file
    local file_focus_areas=()

    # Determine focus areas based on user selection
    SELECTED_AREAS_ARRAY=()
    if [ -n "$FOCUS_AREAS" ]; then
        IFS=',' read -ra SELECTED_AREAS_ARRAY <<< "$FOCUS_AREAS"
        for i in "${!SELECTED_AREAS_ARRAY[@]}"; do
            SELECTED_AREAS_ARRAY[$i]=$(echo "${SELECTED_AREAS_ARRAY[$i]}" | tr -d ' ')
        done
    fi

    # Function to check if a focus area is selected
    is_focus_area_selected() {
        local area="$1"
        if [ ${#SELECTED_AREAS_ARRAY[@]} -eq 0 ]; then
            return 0
        fi
        for selected in "${SELECTED_AREAS_ARRAY[@]}"; do
            if [ "$selected" = "$area" ]; then
                return 0
            fi
        done
        return 1
    }

    # Generate ONE comment per selected focus area per file
    local comments_added=0

    # Security (Focus Area 1)
    if is_focus_area_selected "1"; then
        case "$file" in
            *.java)
                generate_enhanced_comment "$file" "10" "1" "input_validation" "Ensure proper input validation and SQL injection prevention in this Java file." && ((comments_added++))
                ;;
            *.tsx|*.ts)
                generate_enhanced_comment "$file" "5" "1" "input_validation" "Implement proper input validation and XSS prevention in this TypeScript/React file." && ((comments_added++))
                ;;
            *.py)
                generate_enhanced_comment "$file" "8" "1" "input_validation" "Add input validation and secure coding practices in this Python file." && ((comments_added++))
                ;;
            *.proto)
                generate_enhanced_comment "$file" "3" "1" "auth" "Ensure proper authentication and authorization for gRPC services in this proto file." && ((comments_added++))
                ;;
            *)
                generate_enhanced_comment "$file" "5" "1" "input_validation" "Review security implications and add proper input validation." && ((comments_added++))
                ;;
        esac
    fi

    # Code Quality (Focus Area 2)
    if is_focus_area_selected "2"; then
        case "$file" in
            *.java)
                generate_enhanced_comment "$file" "25" "2" "naming" "Improve method and variable naming conventions in this Java file." && ((comments_added++))
                ;;
            *.tsx|*.ts)
                generate_enhanced_comment "$file" "15" "2" "complexity" "Reduce component complexity and improve code organization in this TypeScript/React file." && ((comments_added++))
                ;;
            *.py)
                generate_enhanced_comment "$file" "20" "2" "complexity" "Follow PEP 8 guidelines and reduce function complexity in this Python file." && ((comments_added++))
                ;;
            *.proto)
                generate_enhanced_comment "$file" "12" "2" "naming" "Use consistent naming conventions for messages and services in this proto file." && ((comments_added++))
                ;;
            *.yaml|*.yml)
                generate_enhanced_comment "$file" "8" "2" "naming" "Use consistent naming and proper structure in this YAML configuration file." && ((comments_added++))
                ;;
            *)
                generate_enhanced_comment "$file" "15" "2" "naming" "Improve code organization and naming conventions." && ((comments_added++))
                ;;
        esac
    fi

    # Performance (Focus Area 3)
    if is_focus_area_selected "3"; then
        case "$file" in
            *.java)
                generate_enhanced_comment "$file" "40" "3" "memory_leak" "Review resource management and potential memory leaks in this Java file." && ((comments_added++))
                ;;
            *.tsx|*.ts)
                generate_enhanced_comment "$file" "30" "3" "async" "Optimize re-renders and async operations in this TypeScript/React file." && ((comments_added++))
                ;;
            *.py)
                generate_enhanced_comment "$file" "35" "3" "async" "Consider performance optimizations and async patterns in this Python file." && ((comments_added++))
                ;;
            *)
                generate_enhanced_comment "$file" "25" "3" "async" "Review performance implications and optimize where necessary." && ((comments_added++))
                ;;
        esac
    fi

    # Testing (Focus Area 4)
    if is_focus_area_selected "4"; then
        case "$file" in
            *.java)
                generate_enhanced_comment "$file" "55" "4" "missing_tests" "Add comprehensive unit tests for this Java class." && ((comments_added++))
                ;;
            *.tsx|*.ts)
                generate_enhanced_comment "$file" "45" "4" "missing_tests" "Add component testing and integration tests for this TypeScript/React file." && ((comments_added++))
                ;;
            *.py)
                generate_enhanced_comment "$file" "50" "4" "missing_tests" "Add unit tests and integration tests for this Python file." && ((comments_added++))
                ;;
            *.spec.ts|*.test.ts)
                generate_enhanced_comment "$file" "20" "4" "test_data" "Improve test coverage and use proper test data management." && ((comments_added++))
                ;;
            *)
                generate_enhanced_comment "$file" "40" "4" "missing_tests" "Add appropriate test coverage for this file." && ((comments_added++))
                ;;
        esac
    fi

    # Documentation (Focus Area 5)
    if is_focus_area_selected "5"; then
        case "$file" in
            *.java)
                generate_enhanced_comment "$file" "70" "5" "missing_javadoc" "Add comprehensive Javadoc documentation for this Java class." && ((comments_added++))
                ;;
            *.tsx|*.ts)
                generate_enhanced_comment "$file" "60" "5" "api_docs" "Add JSDoc comments and type documentation for this TypeScript/React file." && ((comments_added++))
                ;;
            *.py)
                generate_enhanced_comment "$file" "65" "5" "missing_javadoc" "Add docstrings and type hints for this Python file." && ((comments_added++))
                ;;
            *.proto)
                generate_enhanced_comment "$file" "25" "5" "api_docs" "Add comprehensive comments for messages and services in this proto file." && ((comments_added++))
                ;;
            *)
                generate_enhanced_comment "$file" "50" "5" "api_docs" "Add clear documentation and comments for this file." && ((comments_added++))
                ;;
        esac
    fi

    # Architecture (Focus Area 6)
    if is_focus_area_selected "6"; then
        case "$file" in
            *.java)
                generate_enhanced_comment "$file" "85" "6" "solid_violation" "Review SOLID principles and dependency injection in this Java class." && ((comments_added++))
                ;;
            *.tsx|*.ts)
                generate_enhanced_comment "$file" "75" "6" "coupling" "Review component architecture and reduce coupling in this TypeScript/React file." && ((comments_added++))
                ;;
            *.py)
                generate_enhanced_comment "$file" "80" "6" "coupling" "Review module structure and reduce coupling in this Python file." && ((comments_added++))
                ;;
            *)
                generate_enhanced_comment "$file" "70" "6" "layer_violation" "Review architectural patterns and maintain proper separation of concerns." && ((comments_added++))
                ;;
        esac
    fi

    echo "   📊 Added $comments_added enhanced comments for $file"
    return $comments_added

    # Check transaction boundaries
    echo "Checking transaction boundaries..."
    grep -n "@Transactional\|beginTransaction\|commit\|rollback" "$file" || true
}

# Function to review exception handling
analyze_exception_handling() {
    local file="$1"
    echo "🛡️ Reviewing exception handling in $file..."

    # Check exception handling patterns
    echo "Checking exception handling patterns..."
    grep -n "try\|catch\|finally\|throw\|throws\|@ExceptionHandler" "$file" || true

    # Check resource cleanup
    echo "Checking resource cleanup..."
    grep -n "close()\|dispose()\|shutdown()\|release()\|try-with-resources\|AutoCloseable" "$file" || true

    # Check error recovery
    echo "Checking error recovery mechanisms..."
    grep -n "@Retry\|@CircuitBreaker\|@Fallback\|@Timeout\|retry(\|fallbackMethod" "$file" || true

    # Check logging
    echo "Checking error logging..."
    grep -n "logger\|log\.\|System\.err\|printStackTrace\|@Slf4j" "$file" || true
}

# Function to analyze security vulnerabilities
analyze_security() {
    local file="$1"
    echo "🔒 Analyzing security vulnerabilities in $file..."

    # Check for security annotations and patterns
    echo "Checking security patterns..."
    grep -n "@Secured\|@PreAuthorize\|@RolesAllowed\|@SecurityRequirement\|SecurityContext" "$file" || true

    # Check for potential SQL injection
    echo "Checking SQL injection vulnerabilities..."
    grep -n "executeQuery(\|createQuery(\|prepareStatement(\|jdbc\|@Query" "$file" || true

    # Check for sensitive data exposure
    echo "Checking sensitive data handling..."
    grep -n "password\|secret\|token\|apiKey\|@Sensitive\|encrypt\|decrypt" "$file" || true

    # Check for XSS vulnerabilities
    echo "Checking XSS vulnerabilities..."
    grep -n "innerHTML\|outerHTML\|document\.write\|eval(\|dangerouslySetInnerHTML" "$file" || true
}

# Function to analyze code quality
analyze_code_quality() {
    local file="$1"
    echo "📊 Analyzing code quality in $file..."

    # Check if this is a React/TypeScript file
    if [[ "$file" == *.tsx ]] || [[ "$file" == *.ts ]] || [[ "$file" == *.jsx ]] || [[ "$file" == *.js ]]; then
        # Use React-specific analysis
        echo "Using React/TypeScript code quality analysis..."

        # Check component complexity
        echo "Checking component complexity..."
        grep -n "if.*if.*if\|for.*for\|while.*while\|switch.*switch\|nested.*ternary" "$file" || true

        # Check function/component length
        echo "Checking function/component length..."
        grep -n "^const.*=.*=>\|^function\|^export.*function\|^export.*const.*=" "$file" || true

        # Check React-specific naming conventions
        echo "Checking React naming conventions..."
        grep -n "^const [a-z]\|^function [a-z]\|^export.*[a-z].*Component" "$file" || true

        # Check for proper TypeScript usage
        echo "Checking TypeScript usage..."
        grep -n ": any\|as any\|@ts-ignore\|@ts-nocheck" "$file" || true

        # Check for React anti-patterns
        echo "Checking React anti-patterns..."
        grep -n "dangerouslySetInnerHTML\|eval(\|innerHTML\|document\.write" "$file" || true
    else
        # Original code quality analysis for other files
        echo "Checking code complexity..."
        grep -n "if.*if.*if\|for.*for\|while.*while\|switch.*switch" "$file" || true
        echo "Checking long methods..."
        grep -n "^[[:space:]]*\(public\|private\|protected\).*{$" "$file" || true
        echo "Checking naming conventions..."
        grep -n "[A-Z][a-z]*[A-Z]\|[a-z]*_[a-z]*" "$file" || true
    fi
}

# Function to analyze performance
analyze_performance() {
    local file="$1"
    echo "⚡ Analyzing performance in $file..."

    # Check if this is a React/TypeScript file
    if [[ "$file" == *.tsx ]] || [[ "$file" == *.ts ]] || [[ "$file" == *.jsx ]] || [[ "$file" == *.js ]]; then
        # Use React-specific performance analysis
        analyze_react_performance "$file"
    else
        # Original performance analysis for other files
        echo "Checking performance annotations..."
        grep -n "@Cacheable\|@Async\|@Scheduled\|@Transactional\|@BatchSize" "$file" || true
        echo "Checking performance patterns..."
        grep -n "for.*list\|while.*iterator\|new.*loop\|Thread\.sleep" "$file" || true
        echo "Checking N+1 query patterns..."
        grep -n "@OneToMany\|@ManyToOne\|@OneToOne\|@ManyToMany\|fetch ?=" "$file" || true
    fi
}

# Function to analyze test coverage
analyze_testing() {
    local file="$1"
    echo "🧪 Analyzing test coverage in $file..."

    # Check if this is a React/TypeScript test file
    if [[ "$file" == *.test.ts* ]] || [[ "$file" == *.spec.ts* ]] || [[ "$file" == *.test.js* ]] || [[ "$file" == *.spec.js* ]]; then
        # Use React-specific testing analysis
        analyze_react_testing "$file"
    else
        # Original testing analysis for other files
        echo "Checking test patterns..."
        grep -n "@Test\|@Before\|@After\|@Mock\|@MockBean\|@SpringBootTest" "$file" || true
        echo "Checking assertions..."
        grep -n "assert\|verify\|should\|expect\|mock" "$file" || true
        echo "Checking test utilities..."
        grep -n "TestUtils\|TestHelper\|@TestConfiguration\|@TestPropertySource" "$file" || true
    fi
}

# Function to analyze documentation
analyze_documentation() {
    local file="$1"
    echo "📚 Analyzing documentation in $file..."

    # Check if this is a React/TypeScript file
    if [[ "$file" == *.tsx ]] || [[ "$file" == *.ts ]] || [[ "$file" == *.jsx ]] || [[ "$file" == *.js ]]; then
        # Use React-specific documentation analysis
        analyze_react_documentation "$file"
    else
        # Original documentation analysis for other files
        echo "Checking code documentation..."
        grep -n "\/\*\*\|@param\|@return\|@throws\|@see\|@since" "$file" || true
        echo "Checking inline comments..."
        grep -n "\/\/.*\|\/\*.*\*\/" "$file" || true
        echo "Checking API documentation..."
        grep -n "@Api\|@ApiOperation\|@ApiResponse\|@ApiParam\|@ApiModel" "$file" || true
    fi
}

# Function to analyze architecture patterns
analyze_architecture() {
    local file="$1"
    echo "🏗️ Analyzing architecture patterns in $file..."

    # Check if this is a React/TypeScript file
    if [[ "$file" == *.tsx ]] || [[ "$file" == *.ts ]] || [[ "$file" == *.jsx ]] || [[ "$file" == *.js ]]; then
        # Use React-specific architecture analysis
        analyze_react_architecture "$file"
    else
        # Original architecture analysis for other files
        echo "Checking design patterns..."
        grep -n "Factory\|Builder\|Singleton\|Strategy\|Observer\|Repository" "$file" || true
        echo "Checking architectural components..."
        grep -n "@Component\|@Service\|@Repository\|@Controller\|@RestController" "$file" || true
        echo "Checking dependency injection..."
        grep -n "@Autowired\|@Inject\|@Value\|@Qualifier\|@DependsOn" "$file" || true
        echo "Checking service boundaries..."
        grep -n "@FeignClient\|@RestController\|@RequestMapping\|@Service" "$file" || true
    fi
}

# Function to extract PR ID from URL or use direct PR ID
extract_pr_id() {
    local input="$1"
    if [[ $input =~ pullrequest/([0-9]+) ]] || [[ $input =~ pullRequest/([0-9]+) ]]; then
        echo "${BASH_REMATCH[1]}"
    elif [[ $input =~ ^[0-9]+$ ]]; then
        echo "$input"
    else
        echo ""
    fi
}

# Interactive mode selection
echo ""
echo "🔧 Choose operation mode:"
echo "   1) Create new PR from current changes"
echo "   2) Review existing PR [provide PR ID or URL]"
echo ""
printf "Select mode [1 or 2]: "
read -r MODE

# Load environment variables and helper functions
source ./env_loader.sh

# Validate environment variables (already loaded by env_loader.sh)
validate_env_variables

# Validate Azure connectivity with improved error handling
validate_azure_connection

# Test Azure DevOps connectivity using centralized function
echo "🔍 Testing Azure DevOps connectivity..."
echo "   Testing URL: $AZURE_ORG/$PROJECT/_apis/git/repositories/$REPO"
TEST_RESPONSE=$(curl -s -o /dev/null -w "%{http_code}" -H "$(get_auth_header)" "$AZURE_ORG/$PROJECT/_apis/git/repositories/$REPO?api-version=$API_VERSION")
echo "   Response code: '$TEST_RESPONSE'"

if [ -z "$TEST_RESPONSE" ]; then
    echo "❌ No response received from Azure DevOps API"
    echo "   Please check:"
    echo "   1. Network connectivity to $AZURE_ORG"
    echo "   2. DNS resolution is working"
    echo "   3. Proxy settings if applicable"
    exit 1
elif [ "$TEST_RESPONSE" = "401" ]; then
    echo "❌ Authentication failed. Please check your PAT token."
    echo "   Make sure the token:"
    echo "   1. Has not expired"
    echo "   2. Has sufficient permissions (Code: Read & Write)"
    echo "   3. Is correctly formatted in the .env file"
    exit 1
elif [ "$TEST_RESPONSE" != "200" ]; then
    echo "❌ Azure DevOps API connection failed with status code: $TEST_RESPONSE"
    echo "   Please check:"
    echo "   1. The AZURE_ORG URL is correct"
    echo "   2. You have network access to the Azure DevOps server"
    echo "   3. The Project name is correct"
    exit 1
else
    echo "✅ Azure DevOps connectivity test passed"
fi

# Handle different modes
if [ "$MODE" = "2" ]; then
    echo ""
    echo "📋 Review Existing PR Mode"
    echo "=========================="

    echo ""
    printf "Enter PR ID or URL: "
    read -r PR_INPUT

    PR_ID=$(extract_pr_id "$PR_INPUT")

    if [ -z "$PR_ID" ]; then
        echo "❌ Invalid PR ID or URL format"
        exit 1
    fi

    echo "✅ Using PR ID: $PR_ID"

    # Verify PR exists
    PR_CHECK=$(azure_api_call "GET" "_apis/git/repositories/genesis-fifa-fi.git/pullRequests/$PR_ID")

    if ! echo "$PR_CHECK" | grep -q '"pullRequestId"'; then
        echo "❌ PR #$PR_ID not found!"
        exit 1
    fi

    PR_TITLE=$(echo "$PR_CHECK" | grep -o '"title":"[^"]*"' | cut -d':' -f2- | tr -d '"')
    SOURCE_BRANCH=$(echo "$PR_CHECK" | grep -o '"sourceRefName":"[^"]*"' | cut -d':' -f2- | tr -d '"' | sed 's|refs/heads/||')

    echo "✅ PR #$PR_ID found: $PR_TITLE"
    echo "   Source Branch: $SOURCE_BRANCH"

    # Get list of changed files
    echo "🔍 Getting changed files from PR..."
    CHANGED_FILES=""

    # For existing PR review, get files from Azure DevOps API
    echo "🔄 Fetching changed files from Azure DevOps API..."

    # Try the better PR iterations endpoint first (this was working in debug)
    echo "📂 Using PR iterations endpoint for better file detection..."
    FILES_RESPONSE=$(azure_api_call "GET" "_apis/git/repositories/genesis-fifa-fi.git/pullRequests/$PR_ID/iterations/1/changes")

    if [ -n "$FILES_RESPONSE" ] && echo "$FILES_RESPONSE" | grep -q '"path"'; then
        # Get appropriate file extensions for the selected review type
        FILE_EXTENSIONS=$(get_file_extensions_filter)
        echo "📄 Filtering for file types: $FILE_EXTENSIONS"

        # Extract file paths and filter for relevant code files based on review type
        CHANGED_FILES=$(echo "$FILES_RESPONSE" | grep -o '"path":"[^"]*"' | cut -d':' -f2 | tr -d '"' | grep -E "$FILE_EXTENSIONS" || true)

        # Debug: Show total files found before and after filtering
        TOTAL_FILES=$(echo "$FILES_RESPONSE" | grep -o '"path":"[^"]*"' | wc -l)
        FILTERED_FILES=$(echo "$CHANGED_FILES" | grep -v '^$' | wc -l)
        echo "📊 Total files in PR: $TOTAL_FILES, Files matching filter: $FILTERED_FILES"

    else
        echo "⚠️  Primary endpoint failed, trying fallback methods..."

        # Fallback: Get PR commits to find the changes
        COMMITS_RESPONSE=$(azure_api_call "GET" "_apis/git/repositories/genesis-fifa-fi.git/pullRequests/$PR_ID/commits")

        # Get the latest commit ID from the PR
        LATEST_COMMIT=$(echo "$COMMITS_RESPONSE" | grep -o '"commitId":"[^"]*"' | head -1 | cut -d':' -f2 | tr -d '"')

        if [ -n "$LATEST_COMMIT" ]; then
            echo "📂 Found latest commit: $LATEST_COMMIT"

            # Get file changes for this commit
            CHANGES_RESPONSE=$(azure_api_call "GET" "_apis/git/repositories/genesis-fifa-fi.git/commits/$LATEST_COMMIT/changes")

            # Get appropriate file extensions for the selected review type
            FILE_EXTENSIONS=$(get_file_extensions_filter)
            echo "📄 Filtering for file types: $FILE_EXTENSIONS"

            # Extract file paths and filter for relevant code files based on review type
            CHANGED_FILES=$(echo "$CHANGES_RESPONSE" | grep -o '"path":"[^"]*"' | cut -d':' -f2 | tr -d '"' | grep -E "$FILE_EXTENSIONS" || true)

            # If no files from commit changes, try the PR files API
            if [ -z "$CHANGED_FILES" ]; then
                echo "🔄 Trying alternative API endpoint for PR files..."
                FILES_RESPONSE=$(azure_api_call "GET" "_apis/git/repositories/genesis-fifa-fi.git/pullRequests/$PR_ID/iterations/1")

                # Try to extract file changes from iterations with same extension filter
                CHANGED_FILES=$(echo "$FILES_RESPONSE" | grep -o '"path":"[^"]*"' | cut -d':' -f2 | tr -d '"' | grep -E "$FILE_EXTENSIONS" || true)
            fi
        else
            echo "⚠️  Could not fetch commit information from API"

            # Get appropriate file extensions for fallback as well
            FILE_EXTENSIONS=$(get_file_extensions_filter)
            echo "📄 Using fallback git diff with filter: $FILE_EXTENSIONS"

            # Fallback: try to get files from git diff (for local analysis)
            if [ "$SKIP_GIT_OPS" = false ]; then
                CHANGED_FILES=$(git diff --cached --name-only 2>/dev/null | grep -E "$FILE_EXTENSIONS" || true)
            fi

            # If no cached files, try last commit
            if [ -z "$CHANGED_FILES" ]; then
                CHANGED_FILES=$(git diff HEAD~1 --name-only 2>/dev/null | grep -E "$FILE_EXTENSIONS" || true)
            fi
        fi
    fi

    # Get coding guidelines and focus areas before analysis
    echo ""
    echo "📝 Coding Guidelines"
    echo "==================="
    echo "Examples: Security best practices, Performance optimization, Clean code principles, etc."
    CODING_GUIDELINES="General best practices: security, performance, maintainability, comprehensive testing, thread-safety, race condition prevention, exception handling"
    echo "Using default coding guidelines: $CODING_GUIDELINES"

    # Get code type for targeted review
    echo ""
    echo "🎯 Code Type Selection"
    echo "====================="
    echo "Select the primary code type for targeted review:"
    echo "   [1] Backend Code Review (Java, Python, APIs(gRPC, REST), proto file, .yaml file format)"
    echo "       📂 Scope: fi-server, fi-applications, portal, platform-simulator, common, and core modules only"
    echo "   [2] Frontend Code Review (React, TypeScript, CSS, UI)"
    echo "       📂 Scope: fe module only"
    echo "   [3] Test Script Review (Playwright, TestNG, Automation)"
    echo "       📂 Scope: fi-e2e-tests and fi-server/tests modules only"
    echo ""
    printf "Select code type [1, 2, or 3]: "
    read -r CODE_TYPE

    # Set specific guidelines and focus areas based on code type
    case "$CODE_TYPE" in
        "1")
            echo "✅ Selected: Backend Code Review"
            echo "   📂 Analyzing modules: fi-server, fi-applications, portal, platform-simulator, common, and core modules only"
            CODE_TYPE_NAME="Backend"
            FOCUS_AREAS="1,2,3,4,5,6,7,8,9,10"
            AVAILABLE_FOCUS_AREAS=(
                "   [1] Security vulnerabilities and best practices"
                "   [2] Code quality and maintainability"
                "   [3] Performance optimization"
                "   [4] Testing coverage and quality"
                "   [5] Documentation and comments"
                "   [6] Architecture and design patterns"
                "   [7] Error handling and edge cases"
                "   [8] Thread-safety and concurrency"
                "   [9] Race condition prevention"
                "   [10] Exception handling and recovery"
            )
            ;;
        "2")
            echo "✅ Selected: Frontend Code Review"
            echo "   📂 Analyzing modules: fe only"
            CODE_TYPE_NAME="Frontend"
            FOCUS_AREAS="1,2,3,4,5,6,7,8,9,10,11,12"
            AVAILABLE_FOCUS_AREAS=(
                "   [1] Security vulnerabilities and best practices"
                "   [2] Code quality and maintainability"
                "   [3] Performance optimization"
                "   [4] Testing coverage and quality"
                "   [5] Documentation and comments"
                "   [6] Architecture and design patterns"
                "   [7] Error handling and edge cases"
                "   [8] Thread-safety and concurrency"
                "   [9] Race condition prevention"
                "   [10] Exception handling and recovery"
                "   [11] CSS should be responsive"
                "   [12] Functions should have short descriptions (input/output parameters)"
            )
            ;;
        "3")
            echo "✅ Selected: Test Script Review"
            echo "   📂 Analyzing modules: fi-e2e-tests and fi-server/tests only"
            CODE_TYPE_NAME="Test Script"
            echo ""
            echo "🧪 Test Framework Selection"
            echo "=========================="
            echo "   [1] Playwright Test (TypeScript best practices)"
            echo "   [2] TestNG Test (Java best practices)"
            echo ""
            printf "Select test framework [1 or 2]: "
            read -r TEST_FRAMEWORK

            if [ "$TEST_FRAMEWORK" = "1" ]; then
                echo "✅ Selected: Playwright Test Framework"
                TEST_TYPE="Playwright"
                FOCUS_AREAS="playwright"
                AVAILABLE_FOCUS_AREAS=(
                    "   • Follow Playwright TypeScript best practices"
                    "   • Ensure Gated CI success"
                    "   • Methods should have clear input/output parameter documentation"
                    "   • Use proper page object model patterns"
                    "   • Implement proper wait strategies"
                    "   • Add comprehensive test coverage"
                )
            elif [ "$TEST_FRAMEWORK" = "2" ]; then
                echo "✅ Selected: TestNG Test Framework"
                TEST_TYPE="TestNG"
                FOCUS_AREAS="testng"
                AVAILABLE_FOCUS_AREAS=(
                    "   • Follow TestNG best practices"
                    "   • Ensure Gated CI success"
                    "   • Should NOT modify Java dev code to make tests pass"
                    "   • Use proper test annotations and grouping"
                    "   • Implement data-driven testing where appropriate"
                    "   • Add proper test documentation"
                )
            else
                echo "⚠️  Invalid selection, defaulting to Playwright"
                TEST_TYPE="Playwright"
                FOCUS_AREAS="playwright"
                AVAILABLE_FOCUS_AREAS=(
                    "   • Follow Playwright TypeScript best practices"
                    "   • Ensure Gated CI success"
                    "   • Methods should have clear input/output parameter documentation"
                )
            fi
            ;;
        *)
            echo "⚠️  Invalid selection, defaulting to Backend Code Review"
            CODE_TYPE="1"
            CODE_TYPE_NAME="Backend"
            FOCUS_AREAS="1,2,3,4,5,6,7,8,9,10"
            AVAILABLE_FOCUS_AREAS=(
                "   [1] Security vulnerabilities and best practices"
                "   [2] Code quality and maintainability"
                "   [3] Performance optimization"
                "   [4] Testing coverage and quality"
                "   [5] Documentation and comments"
                "   [6] Architecture and design patterns"
                "   [7] Error handling and edge cases"
                "   [8] Thread-safety and concurrency"
                "   [9] Race condition prevention"
                "   [10] Exception handling and recovery"
            )
            ;;
    esac

    # Define mapping from focus area numbers to analysis functions
    declare -A AREA_FUNC_MAP
    AREA_FUNC_MAP[1]="analyze_security"
    AREA_FUNC_MAP[2]="analyze_code_quality"
    AREA_FUNC_MAP[3]="analyze_performance"
    AREA_FUNC_MAP[4]="analyze_testing"
    AREA_FUNC_MAP[5]="analyze_documentation"
    AREA_FUNC_MAP[6]="analyze_architecture"
    AREA_FUNC_MAP[7]="analyze_exception_handling"
    AREA_FUNC_MAP[8]="analyze_threading_issues"
    AREA_FUNC_MAP[9]="analyze_race_conditions"
    AREA_FUNC_MAP[10]="analyze_exception_handling"

    # Show selected focus areas with numbers
    echo ""
    echo "🎯 $CODE_TYPE_NAME Review Focus Areas"
    echo "====================================="
    echo "Focus areas for $CODE_TYPE_NAME code review:"
    for i in "${!AVAILABLE_FOCUS_AREAS[@]}"; do
        idx=$((i+1))
        echo "$idx) ${AVAILABLE_FOCUS_AREAS[$i]}"
    done
    echo ""

    # Allow customization of focus areas for Backend and Frontend
    if [ "$CODE_TYPE" = "1" ] || [ "$CODE_TYPE" = "2" ]; then
        printf "Enter focus areas [e.g., 1,2,4 or press Enter for all]: "
        read -r CUSTOM_FOCUS_AREAS

        if [ -n "$CUSTOM_FOCUS_AREAS" ]; then
            FOCUS_AREAS="$CUSTOM_FOCUS_AREAS"
            echo "✅ Using custom focus areas: $FOCUS_AREAS"
        else
            echo "✅ Using all available focus areas: $FOCUS_AREAS"
        fi
    fi

    echo ""
    echo "✅ Configuration Complete!"
    echo "   Guidelines: $CODING_GUIDELINES"
    echo "   Focus Areas: $FOCUS_AREAS"
    echo ""

    echo "🔍 Analyzing code quality issues..."
    if [ -n "$CHANGED_FILES" ]; then
        echo "📁 Found files to analyze:"
        echo "$CHANGED_FILES" | sed 's/^/   - /'
    else
        echo "   No code files found for analysis"
    fi

    for file in $CHANGED_FILES; do
        if [[ -f "$file" ]]; then
            echo ""
            echo "📁 Analyzing file: $file"
            echo "==============================="

            # Run analysis based on selected focus areas
            if [ "$CODE_TYPE" = "1" ] || [ "$CODE_TYPE" = "2" ]; then
                echo "🔍 Selected focus areas: $FOCUS_AREAS"
                if [ -n "$FOCUS_AREAS" ]; then
                    # Parse selected areas and run corresponding functions
                    IFS=',' read -ra SELECTED <<< "$FOCUS_AREAS"
                    echo "🔧 Running analysis for areas: ${SELECTED[*]}"
                    for idx in "${SELECTED[@]}"; do
                        # Trim whitespace and get function
                        idx=$(echo "$idx" | tr -d ' ')
                        func="${AREA_FUNC_MAP[$idx]}"
                        if [ -n "$func" ]; then
                            echo "   Running: $func (area $idx)"
                            $func "$file"
                        else
                            echo "   Warning: No function mapped for area $idx"
                        fi
                    done
                else
                    echo "🔧 No specific focus areas - running all analysis functions"
                    # Run all analysis functions if no specific areas selected
                    for i in {1..10}; do
                        func="${AREA_FUNC_MAP[$i]}"
                        if [ -n "$func" ]; then
                            echo "   Running: $func (area $i)"
                            $func "$file"
                        fi
                    done
                fi
            else
                # For test code, run all functions (or customize as needed)
                for area in "${AVAILABLE_FOCUS_AREAS[@]}"; do
                    # For test code, you might want to run specific test-focused analysis
                    case "$area" in
                        *"Security"*) analyze_security "$file" ;;
                        *"Code quality"*) analyze_code_quality "$file" ;;
                        *"Performance"*) analyze_performance "$file" ;;
                        *"Testing"*) analyze_testing "$file" ;;
                        *"Documentation"*) analyze_documentation "$file" ;;
                        *"Architecture"*) analyze_architecture "$file" ;;
                        *"Thread-safety"*) analyze_threading_issues "$file" ;;
                        *"Race condition"*) analyze_race_conditions "$file" ;;
                        *"Exception"*) analyze_exception_handling "$file" ;;
                    esac
                done
            fi
        else
            echo "   Warning: File $file not found, skipping"
        fi
    done

    # Post review comments for existing PR
    echo ""
    echo "📝 Adding automated review comments to PR #$PR_ID..."
    COMMENT_COUNT=0

    # Post comprehensive review summary
    if [ -n "$CHANGED_FILES" ]; then
        CHANGED_FILES_LIST=$(echo "$CHANGED_FILES" | tr ' ' '\n' | grep -v '^$')
        FILE_COUNT=$(echo "$CHANGED_FILES_LIST" | wc -l)

        SUMMARY_CONTENT="**Automated Code Review Summary**\n"
        SUMMARY_CONTENT+="**Review Type:** $CODE_TYPE_NAME Code\n\n"
        SUMMARY_CONTENT+="**Guidelines Applied:**\n$CODING_GUIDELINES\n\n"

        # Show selected guidelines/focus areas
        if [ "$CODE_TYPE" = "1" ] || [ "$CODE_TYPE" = "2" ]; then
            SUMMARY_CONTENT+="**Selected Guidelines/Focus Areas:**\n"
            IFS=',' read -ra SELECTED_AREAS <<< "$FOCUS_AREAS"
            for idx in "${SELECTED_AREAS[@]}"; do
                idx=$(echo "$idx" | tr -d ' ')
                # Print the corresponding focus area description
                if [[ "$idx" =~ ^[0-9]+$ ]] && [ "$idx" -le "${#AVAILABLE_FOCUS_AREAS[@]}" ]; then
                    SUMMARY_CONTENT+="${AVAILABLE_FOCUS_AREAS[$((idx-1))]}\n"
                fi
            done
            SUMMARY_CONTENT+="\n"
        elif [ "$CODE_TYPE_NAME" = "Test Script" ]; then
            SUMMARY_CONTENT+="**Selected Guidelines/Focus Areas:**\n"
            for area in "${AVAILABLE_FOCUS_AREAS[@]}"; do
                SUMMARY_CONTENT+="$area\n"
            done
            SUMMARY_CONTENT+="\n"
        fi

        # Add Playwright best practices if applicable
        if [ "$CODE_TYPE_NAME" = "Test Script" ] && [ "$TEST_TYPE" = "Playwright" ]; then
            SUMMARY_CONTENT+="**Playwright Test Review**\n"
            SUMMARY_CONTENT+="✅ Use page object model patterns\n"
            SUMMARY_CONTENT+="⏱️ Implement proper wait strategies (avoid waitForTimeout())\n"
            SUMMARY_CONTENT+="📝 Add JSDoc documentation for all test methods\n"
            SUMMARY_CONTENT+="🧪 Use data-testid attributes and group tests with test.describe()\n"
            SUMMARY_CONTENT+="🔄 Use test.beforeEach() for setup and handle flaky tests with retries\n\n"
        fi

        SUMMARY_CONTENT+="**Files Reviewed:** $FILE_COUNT file(s)\n"
        while IFS= read -r file; do
            SUMMARY_CONTENT+="$file\n"
        done <<< "$CHANGED_FILES_LIST"

        SUMMARY_CONTENT+="\n**General Next Steps for All Comments:**\n"
        SUMMARY_CONTENT+="\n• Review and prioritize each inline comment based on your project requirements"
        SUMMARY_CONTENT+="\n• Create tickets/tasks for issues that require significant refactoring"
        SUMMARY_CONTENT+="\n• Address security issues first - these should be fixed before deployment"
        SUMMARY_CONTENT+="\n• Run tests after implementing suggested changes to ensure nothing breaks"
        SUMMARY_CONTENT+="\n• Update documentation if architectural or API changes are made\n"
        SUMMARY_CONTENT+="\nThis is an automated review summary. Please review the suggestions and apply them as appropriate.\n"
    fi

    # Post summary comment
    SUMMARY_JSON="{\"comments\":[{\"parentCommentId\":0,\"content\":\"$(echo "$SUMMARY_CONTENT" | sed 's/"/\\"/g' | tr '\n' ' ')\",\"commentType\":1}],\"status\":1}"
    RESPONSE=$(azure_api_call "POST" "_apis/git/repositories/genesis-fifa-fi.git/pullRequests/$PR_ID/threads" "$SUMMARY_JSON")

    if echo "$RESPONSE" | grep -q '"id"'; then
        ((COMMENT_COUNT++))
        echo "✅ Posted review summary comment"
    fi

    # Post inline comments for specific issues and recommendations
    for file in $CHANGED_FILES; do
        echo "   Adding enhanced inline comments for: $file"

        # For Playwright tests, add specific file-level comments
        if [ "$CODE_TYPE_NAME" = "Test Script" ] && [ "$TEST_TYPE" = "Playwright" ]; then
            # Generate Playwright-specific file comments
            generate_playwright_file_comment "$file"
        else
            # Use enhanced comprehensive analysis with deduplication
            analyze_file_comprehensively "$file"
        fi

        # Small delay to avoid rate limiting
        sleep 0.5
    done

    echo "✅ Added review comments to PR #$PR_ID"
    else
        # Post general completion comment if no specific files found
        curl -s -X POST \
          -H "Content-Type: application/json" \
          -H "Authorization: Basic $(echo -n ":$AZURE_TOKEN" | base64)" \
          -d '{"comments":[{"parentCommentId":0,"content":"🤖 **Automated Code Review Completed**\n\nThis PR has been automatically analyzed for:\n- Security vulnerabilities\n- Code quality issues\n- Performance optimizations\n- Testing coverage\n- Documentation completeness\n- Architecture patterns\n- Threading safety\n- Exception handling\n\nNo specific code files were found for detailed analysis.","commentType":1}],"status":1}' \
          "https://il-app-128/DefaultCollection/Genesis/_apis/git/repositories/genesis-fifa-fi.git/pullRequests/$PR_ID/threads?api-version=6.0" > /dev/null

        echo "✅ Posted review completion comment"
    fi


# Add success message
echo ""
echo "🎉 ===== ENHANCED PR REVIEW COMPLETED ====="
echo "✅ Mode: $([ "$MODE" = "1" ] && echo "New PR Created" || echo "Existing PR Reviewed")"
echo "✅ Custom Guidelines Applied: $CODING_GUIDELINES"
if [ -n "$FOCUS_AREAS" ] && [ "$FOCUS_AREAS" != "playwright" ] && [ "$FOCUS_AREAS" != "testng" ]; then
    echo "✅ Selected Focus Areas: $FOCUS_AREAS"
elif [ -n "$TEST_TYPE" ]; then
    echo "✅ Test Framework: $TEST_TYPE"
fi
echo "✅ Code analysis completed successfully"
echo ""
echo "=============================================="

